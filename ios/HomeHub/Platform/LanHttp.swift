import Foundation
import Network
import Darwin
import HomeHubCore

/// Thrown when a host resolves to anything outside the local network.
struct NotLanError: Error, LocalizedError {
    let host: String
    var errorDescription: String? { "\(host) is not on the local network" }
}

struct HttpError: Error, LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Status, headers (names in lower case) and body of an answer.
struct HttpAnswer {
    let code: Int
    let headers: [String: String]
    let body: String
    func header(_ name: String) -> String? { headers[name.lowercased()] }
}

/// The only HTTP client in the app (AGENTS.md, hard rules), as Android's `LanHttp`: resolves the host, refuses it
/// unless every address it resolves to is on the LAN, then connects to that checked address itself (not the name
/// again). Plain HTTP/1.1 over Network.framework, so App Transport Security and redirects never come into it. Every
/// request has a hard deadline, so a dead network can never leave a request hanging.
struct LanHttp {
    var timeout: TimeInterval = 3
    var port: UInt16 = 80

    func get(_ host: String, _ path: String) async throws -> String { try checked(await send(host, path, method: "GET", body: nil)) }

    func post(_ host: String, _ path: String, _ body: String) async throws -> String {
        try checked(await send(host, path, method: "POST", body: body, headers: ["Content-Type": "application/json"]))
    }

    // A JSON body is passed on even with an error status: Shelly reports RPC errors that way.
    private func checked(_ a: HttpAnswer) throws -> String {
        if !(200..<300).contains(a.code) && !a.body.trimmingCharacters(in: .whitespaces).hasPrefix("{") { throw HttpError(message: "HTTP \(a.code)") }
        return a.body
    }

    /// A request whose status the caller handles itself (the bridge login answers 401 with a challenge). A POST always
    /// carries `Content-Length` (0 when empty): the bridge refuses a POST without it (HTTP 411).
    func send(_ host: String, _ path: String, method: String, body: String?, headers: [String: String] = [:]) async throws -> HttpAnswer {
        let address = try await Self.resolveLan(host)
        let bytes = Array((body ?? "").utf8)
        var request = "\(method) \(path) HTTP/1.1\r\nHost: \(Self.hostHeader(address, port))\r\nConnection: close\r\nAccept: */*\r\n"
        for (k, v) in headers { request += "\(k): \(v)\r\n" }
        if body != nil || method == "POST" || method == "PUT" { request += "Content-Length: \(bytes.count)\r\n" }
        request += "\r\n"
        let raw = try await Self.exchange(address, port, Array(request.utf8) + bytes, timeout: timeout)
        return try Self.parse(raw)
    }

    // MARK: resolving

    /// All addresses of [host] must be on the LAN; IPv4 is preferred. Returns the checked address as a literal.
    static func resolveLan(_ host: String) async throws -> String {
        let name = host.trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
        if let literal = parseIpLiteral(name) {
            guard isLanAddress(literal) else { throw NotLanError(host: host) }
            return name
        }
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try resolveBlocking(name) })
            }
        }
    }

    private static func resolveBlocking(_ host: String) throws -> String {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &list) == 0, let first = list else { throw NotLanError(host: host) }
        defer { freeaddrinfo(list) }
        var v4: String?, v6: String?
        for p in sequence(first: first, next: { $0.pointee.ai_next }) {
            guard let sa = p.pointee.ai_addr else { continue }
            var bytes: [UInt8]
            if sa.pointee.sa_family == UInt8(AF_INET) {
                bytes = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { withUnsafeBytes(of: $0.pointee.sin_addr) { Array($0) } }
            } else if sa.pointee.sa_family == UInt8(AF_INET6) {
                bytes = sa.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { withUnsafeBytes(of: $0.pointee.sin6_addr) { Array($0) } }
            } else { continue }
            // Every address must be local, not just the first: a name must not smuggle in a public one.
            guard isLanAddress(bytes) else { throw NotLanError(host: host) }
            if bytes.count == 4 { v4 = v4 ?? bytes.map(String.init).joined(separator: ".") } else {
                v6 = v6 ?? stride(from: 0, to: 16, by: 2).map { String(UInt16(bytes[$0]) << 8 | UInt16(bytes[$0 + 1]), radix: 16) }.joined(separator: ":")
            }
        }
        guard let address = v4 ?? v6 else { throw NotLanError(host: host) }
        return address
    }

    private static func hostHeader(_ address: String, _ port: UInt16) -> String {
        let h = address.contains(":") ? "[\(address)]" : address
        return port == 80 ? h : "\(h):\(port)"
    }

    // MARK: the exchange

    private final class Once {
        private let lock = NSLock()
        private var done = false
        func claim() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
    }

    /// Opens a TCP connection to the checked [address], sends [request], reads until the server closes.
    static func exchange(_ address: String, _ port: UInt16, _ request: [UInt8], timeout: TimeInterval) async throws -> [UInt8] {
        let connection = NWConnection(host: NWEndpoint.Host(address), port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        let queue = DispatchQueue(label: "lanhttp")
        let once = Once()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[UInt8], Error>) in
                var received = [UInt8]()
                func finish(_ result: Result<[UInt8], Error>) {
                    guard once.claim() else { return }
                    connection.cancel()
                    continuation.resume(with: result)
                }
                func read() {
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, complete, error in
                        if let data { received += data }
                        if complete || (error != nil && !received.isEmpty) { finish(.success(received)) } else if let error { finish(.failure(error)) } else { read() }
                    }
                }
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        connection.send(content: Data(request), completion: .contentProcessed { error in
                            if let error { finish(.failure(error)) } else { read() }
                        })
                    case .failed(let error): finish(.failure(error))
                    case .waiting(let error): finish(.failure(error)) // no route (no Wi-Fi, VPN down): don't wait for one
                    default: break
                    }
                }
                connection.start(queue: queue)
                queue.asyncAfter(deadline: .now() + timeout * 2 + 0.5) { finish(.failure(HttpError(message: "\(address) did not answer in time"))) }
            }
        } onCancel: {
            connection.cancel()
        }
    }

    /// Status line, headers and body (Content-Length, chunked, or up to the close).
    static func parse(_ raw: [UInt8]) throws -> HttpAnswer {
        let separator: [UInt8] = [13, 10, 13, 10]
        guard let end = (0..<max(0, raw.count - 3)).first(where: { Array(raw[$0..<$0 + 4]) == separator }) else {
            throw HttpError(message: "No HTTP answer")
        }
        let head = String(decoding: raw[0..<end], as: UTF8.self).components(separatedBy: "\r\n")
        let status = head.first?.split(separator: " ") ?? []
        guard status.count >= 2, status[0].hasPrefix("HTTP/"), let code = Int(status[1]) else { throw HttpError(message: "No HTTP answer") }
        var headers = [String: String]()
        for line in head.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            if headers[name] == nil { headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces) }
        }
        var body = Array(raw[(end + 4)...])
        if headers["transfer-encoding"]?.lowercased().contains("chunked") == true {
            var out = [UInt8](), i = 0
            while i < body.count {
                guard let lineEnd = (i..<max(i, body.count - 1)).first(where: { body[$0] == 13 && body[$0 + 1] == 10 }) else { break }
                let sizeText = String(decoding: body[i..<lineEnd], as: UTF8.self).split(separator: ";").first.map(String.init) ?? ""
                guard let size = Int(sizeText.trimmingCharacters(in: .whitespaces), radix: 16), size > 0 else { break }
                let start = lineEnd + 2
                guard start + size <= body.count else { out += body[start...]; break }
                out += body[start..<start + size]
                i = start + size + 2
            }
            body = out
        } else if let length = headers["content-length"].flatMap({ Int($0) }), length < body.count {
            body = Array(body[0..<length])
        }
        return HttpAnswer(code: code, headers: headers, body: String(decoding: body, as: UTF8.self))
    }
}
