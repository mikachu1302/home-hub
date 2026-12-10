import XCTest
import Network
@testable import HomeHub
import HomeHubCore

/// A tiny HTTP server on loopback for the tests (made-up answers, no real device): one request per connection.
final class FakeHttpServer {
    struct Request {
        let method: String
        let path: String
        let headers: [String: String]
        let body: String
    }

    typealias Handler = (Request) -> (code: Int, headers: [String: String], body: String)?

    private let listener: NWListener
    private let queue = DispatchQueue(label: "fake-http")
    private let lock = NSLock()
    private var log = [Request]()
    let handler: Handler

    var port: UInt16 { listener.port?.rawValue ?? 0 }
    var requests: [Request] { lock.lock(); defer { lock.unlock() }; return log }

    /// [handler] returning nil keeps the connection open without an answer (a device that went silent).
    init(handler: @escaping Handler) throws {
        self.handler = handler
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] c in self?.serve(c) }
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.start(queue: queue)
        _ = ready.wait(timeout: .now() + 5)
    }

    func stop() { listener.cancel() }

    private func serve(_ c: NWConnection) {
        c.start(queue: queue)
        var buffer = [UInt8]()
        func read() {
            c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, complete, _ in
                guard let self else { return }
                if let data { buffer += data }
                if let request = Self.parse(buffer) {
                    self.lock.lock(); self.log.append(request); self.lock.unlock()
                    guard let answer = self.handler(request) else { return }
                    var text = "HTTP/1.1 \(answer.code) X\r\nConnection: close\r\nContent-Length: \(answer.body.utf8.count)\r\n"
                    for (k, v) in answer.headers { text += "\(k): \(v)\r\n" }
                    text += "\r\n" + answer.body
                    c.send(content: Data(text.utf8), completion: .contentProcessed { _ in c.cancel() })
                } else if !complete {
                    read()
                }
            }
        }
        read()
    }

    private static func parse(_ raw: [UInt8]) -> Request? {
        let text = String(decoding: raw, as: UTF8.self)
        guard let end = text.range(of: "\r\n\r\n") else { return nil }
        let lines = text[..<end.lowerBound].components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count >= 2 else { return nil }
        var headers = [String: String]()
        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
        }
        let body = String(text[end.upperBound...])
        let length = Int(headers["content-length"] ?? "0") ?? 0
        guard body.utf8.count >= length else { return nil }
        return Request(method: String(first[0]), path: String(first[1]), headers: headers, body: body)
    }
}

/// The LAN-only client against a fake device on loopback (Android: LanHttpTest).
final class LanHttpTests: XCTestCase {
    func testRpcIsJsonPost() async throws {
        let server = try FakeHttpServer { _ in (200, [:], #"{"id":1,"result":{"was_on":false}}"#) }
        defer { server.stop() }
        let body = try await LanHttp(timeout: 2, port: server.port).post("127.0.0.1", "/rpc", ShellyJson.request(1, "Switch.Set", ShellyJson.setParams(0, true)))
        XCTAssertTrue(body.contains("was_on"))
        let r = try XCTUnwrap(server.requests.first)
        XCTAssertEqual(r.method, "POST")
        XCTAssertEqual(r.path, "/rpc")
        XCTAssertEqual(r.headers["content-type"], "application/json")
        XCTAssertEqual(JsonObject(text: r.body)?.optString("method"), "Switch.Set")
    }

    func testDeviceErrorWithErrorStatusKeepsMessage() async throws {
        let server = try FakeHttpServer { _ in (500, [:], #"{"id":1,"error":{"code":-105,"message":"Argument 'id', value 7 not found!"}}"#) }
        defer { server.stop() }
        let body = try await LanHttp(timeout: 2, port: server.port).post("127.0.0.1", "/rpc", "{}")
        XCTAssertThrowsError(try ShellyJson.result(body)) { XCTAssertEqual(($0 as? ShellyError)?.message, "Argument 'id', value 7 not found!") }
    }

    func testNonJsonErrorIsAnError() async throws {
        let server = try FakeHttpServer { _ in (404, [:], "Not Found") }
        defer { server.stop() }
        do {
            _ = try await LanHttp(timeout: 2, port: server.port).get("127.0.0.1", "/shelly")
            XCTFail("expected an error")
        } catch let e as HttpError {
            XCTAssertEqual(e.message, "HTTP 404")
        }
    }

    func testSilentDeviceTimesOut() async throws {
        let server = try FakeHttpServer { _ in nil }
        defer { server.stop() }
        let start = Date()
        do {
            _ = try await LanHttp(timeout: 0.5, port: server.port).get("127.0.0.1", "/shelly")
            XCTFail("expected a timeout")
        } catch {
            XCTAssertLessThan(Date().timeIntervalSince(start), 5)
        }
    }

    func testPublicAddressIsRefusedBeforeConnecting() async {
        for host in ["8.8.8.8", "2001:4860:4860::8888", "[2001:4860:4860::8888]"] {
            do {
                _ = try await LanHttp(timeout: 1).get(host, "/")
                XCTFail("\(host) must be refused")
            } catch {
                XCTAssertTrue(error is NotLanError, "\(host): \(error)")
            }
        }
    }

    func testChunkedAnswersAreJoined() throws {
        let raw = Array("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n4\r\nWiki\r\n5\r\npedia\r\n0\r\n\r\n".utf8)
        XCTAssertEqual(try LanHttp.parse(raw).body, "Wikipedia")
    }
}

/// The IR Bridge's digest login against a fake ESPHome bridge (Android: IrBridgeClientTest). Made-up login.
final class IrBridgeClientTests: XCTestCase {
    private let login = BridgeLogin(user: "bridge-user", password: "made-up")
    private var server: FakeHttpServer!

    override func setUpWithError() throws {
        let login = self.login
        server = try FakeHttpServer { r in
            func hex() -> String { UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased() }
            guard let auth = r.headers["authorization"], Self.valid(auth, r.method, login) else {
                return (401, ["WWW-Authenticate": "Digest realm=\"Login Required\", qop=\"auth\", nonce=\"\(hex())\", opaque=\"\(hex())\""], "")
            }
            if r.method == "POST" && r.headers["content-length"] == nil { return (411, [:], "") }
            if !r.path.hasPrefix("/button/Amp%20") { return (404, [:], "") }
            return r.method == "POST" ? (200, [:], "") : (200, [:], #"{"id":"button-amp_volume_up","name":"Amp Volume Up"}"#)
        }
    }

    override func tearDown() { server.stop() }

    private static func valid(_ header: String, _ method: String, _ login: BridgeLogin) -> Bool {
        var p = [String: String]()
        let regex = try! NSRegularExpression(pattern: #"(\w+)=(?:"([^"]*)"|([^,\s]+))"#)
        let text = header.replacingOccurrences(of: "Digest ", with: "")
        for m in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            let key = String(text[Range(m.range(at: 1), in: text)!])
            let value = Range(m.range(at: 2), in: text).map { String(text[$0]) } ?? Range(m.range(at: 3), in: text).map { String(text[$0]) } ?? ""
            p[key] = value
        }
        guard p["username"] == login.user else { return false }
        let ha1 = MD5.hex(Array("\(login.user):\(p["realm"] ?? ""):\(login.password)".utf8))
        let ha2 = MD5.hex(Array("\(method):\(p["uri"] ?? "")".utf8))
        return p["response"] == MD5.hex(Array("\(ha1):\(p["nonce"] ?? ""):\(p["nc"] ?? ""):\(p["cnonce"] ?? ""):\(p["qop"] ?? ""):\(ha2)".utf8))
    }

    private func client() -> IrBridgeClient { IrBridgeClient(http: LanHttp(timeout: 2, port: server.port)) }

    func testLoginOnceThenOneRequestPerPress() async throws {
        let c = client()
        try await c.press("127.0.0.1", login, AmpKeys.volumeUp)
        XCTAssertEqual(server.requests.count, 2, "challenge + press")
        try await c.press("127.0.0.1", login, AmpKeys.volumeDown)
        try await c.press("127.0.0.1", login, AmpKeys.mute)
        XCTAssertEqual(server.requests.count, 4, "the challenge is reused")
        XCTAssertEqual(server.requests.filter { $0.method == "POST" && $0.headers["authorization"] != nil }.map(\.path),
                       ["/button/Amp%20Volume%20Up/press", "/button/Amp%20Volume%20Down/press", "/button/Amp%20Mute/press"])
    }

    func testCheckSendsNothing() async throws {
        try await client().check("127.0.0.1", login, AmpKeys.volumeUp)
        XCTAssertTrue(server.requests.allSatisfy { $0.method == "GET" })
    }

    func testWrongPassword() async {
        await expect("User or password is wrong.") { try await self.client().press("127.0.0.1", BridgeLogin(user: "bridge-user", password: "wrong"), AmpKeys.mute) }
        XCTAssertEqual(server.requests.count, 2, "one challenge, one failed answer")
    }

    func testNoLogin() async {
        await expect("The bridge asks for a login. Enter it in Settings.") { try await self.client().press("127.0.0.1", nil, AmpKeys.mute) }
    }

    func testUnknownKey() async {
        await expect("The bridge has no key \"Tv Power\". Check its firmware.") {
            try await self.client().press("127.0.0.1", self.login, IrKey("TV power", "Tv Power"))
        }
    }

    private func expect(_ message: String, _ block: () async throws -> Void) async {
        do {
            try await block()
            XCTFail("expected: \(message)")
        } catch {
            XCTAssertEqual((error as? BridgeError)?.message, message)
        }
    }
}
