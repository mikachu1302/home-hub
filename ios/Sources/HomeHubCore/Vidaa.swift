import Foundation

/// The Hisense TV's own remote protocol (VIDAA): MQTT over TLS on port 36669, the same the Hisense app speaks
/// (docs/PROTOCOLS.md, "Hisense TV"). This file is the pure part: the login, the topics, the keys, what the TV's
/// messages mean and what is stored. Cases: spec/fixtures/vidaa.json (made-up values).
public let VIDAA_PORT = 36669

/// The TV's UPnP description (plain HTTP): it names the protocol version, which decides the login scheme.
public let VIDAA_INFO_PORT = 38400
public let VIDAA_INFO_PATH = "/MediaServer/rendererdevicedesc.xml"

/// A message for the user.
public struct VidaaError: Error, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
}

/// The login scheme, by the TV's protocol version. The raw value is stored, so it never changes.
public enum VidaaAuth: String, CaseIterable {
    case legacy, middle, modern
    public var id: String { rawValue }
}

private func firstMatch(_ pattern: String, _ text: String, options: NSRegularExpression.Options = []) -> [String]? {
    guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
    let ns = text as NSString
    guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
    return (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
}

/// `transport_protocol=3290` (or `<transport_protocol>3290<`) in the TV's UPnP description; nil when it has none.
public func vidaaProtocol(_ description: String) -> Int? {
    firstMatch(#"transport_protocol\s*(?:[=:>])\s*([0-9]{1,9})"#, description, options: [.caseInsensitive]).flatMap { Int($0[1]) }
}

/// The schemes to try, in order: the one for `protocolVersion`, or all three (newest first) when the TV did not say.
public func vidaaAuthOrder(_ protocolVersion: Int?) -> [VidaaAuth] {
    guard let v = protocolVersion else { return [.modern, .middle, .legacy] }
    return v >= 3290 ? [.modern] : v >= 3000 ? [.middle] : [.legacy]
}

/// A MAC address as `AA:BB:CC:DD:EE:FF` (the login depends on the exact spelling), or nil when `text` is none.
public func vidaaMac(_ text: String) -> String? {
    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard firstMatch(#"^[0-9A-Fa-f]{2}([:-]?[0-9A-Fa-f]{2}){5}$"#, t) != nil else { return nil }
    let hex = Array(t.filter { $0 != ":" && $0 != "-" }.uppercased())
    return stride(from: 0, to: 12, by: 2).map { String(hex[$0...($0 + 1)]) }.joined(separator: ":")
}

/// An id for this phone as a client of the TV: shaped like a (locally administered) MAC address, made at pairing.
public func newVidaaClient(random: () -> Int64) -> String {
    let r = UInt64(bitPattern: random())
    return "02:" + (0..<5).map { String(format: "%02X", Int((r >> (8 * UInt64($0))) & 0xFF)) }.joined(separator: ":")
}

/// The MQTT login. A credential: never logged.
public struct VidaaLogin: Equatable, CustomStringConvertible {
    public let clientId: String
    public let username: String
    public let password: String
    public init(clientId: String, username: String, password: String) { self.clientId = clientId; self.username = username; self.password = password }
    public var description: String { "VidaaLogin(\(clientId), ***)" }
}

private let vidaaPattern = "38D65DC30F45109A369A86FCE866A85B"
private let vidaaTimeXor: Int64 = 0x5698_1477_2b03_a968

private func md5Upper(_ s: String) -> String { MD5.hex(Array(s.utf8)).uppercased() }

/// The login for a first connection (pairing), derived from the client's id `client` (`AA:BB:CC:DD:EE:FF`) and the
/// time in seconds, as Hisense's app does (worked out by the `vidaa-control` project). After pairing the password is
/// the token the TV issued (`VidaaPairing`).
public func vidaaLogin(client: String, time: Int64, auth: VidaaAuth) -> VidaaLogin {
    let race = String(md5Upper("\(vidaaPattern)$\(client)").prefix(6))
    let username = auth == .legacy ? "his$\(time)" : "his$\(time ^ vidaaTimeXor)"
    let suffix = auth == .modern ? "h!i@s#$v%i^d&a*a" : "h*i&s%e!r^v0i1c9"
    let remainder = String(time).reduce(0) { $0 + ($1.wholeNumberValue ?? 0) } % 10
    let value = String(md5Upper("his\(remainder)\(suffix)").prefix(6))
    return VidaaLogin(clientId: "\(client)$his$\(race)_vidaacommon_001", username: username, password: md5Upper("\(time)$\(value)"))
}

/// The topics of one client. Commands go to `/remoteapp/tv/…`, answers and broadcasts come on `/remoteapp/mobile/…`.
public struct VidaaTopics {
    public let clientId: String
    public init(_ clientId: String) { self.clientId = clientId }

    private func action(_ service: String, _ name: String) -> String { "/remoteapp/tv/\(service)/\(clientId)/actions/\(name)" }
    private func data(_ service: String, _ name: String) -> String { "/remoteapp/mobile/\(clientId)/\(service)/data/\(name)" }

    public var sendKey: String { action("remote_service", "sendkey") }
    /// Asks the TV to show its pairing PIN.
    public var connect: String { action("ui_service", "vidaa_app_connect") }
    public var authCode: String { action("ui_service", "authenticationcode") }
    public var authClose: String { action("ui_service", "authenticationcodeclose") }
    public var getToken: String { "/remoteapp/tv/platform_service/\(clientId)/data/gettoken" }
    public var getState: String { action("ui_service", "gettvstate") }
    public var getVolume: String { action("platform_service", "getvolume") }
    public var sourceList: String { action("ui_service", "sourcelist") }
    public var changeSource: String { action("ui_service", "changesource") }

    /// What the client subscribes to after connecting.
    public var subscriptions: [String] {
        [
            Self.state, Self.volume, Self.volumeChange,
            data("ui_service", "sourcelist"),
            data("ui_service", "authentication"),
            data("ui_service", "authenticationcode"),
            data("platform_service", "tokenissuance"),
        ]
    }

    public static let state = "/remoteapp/mobile/broadcast/ui_service/state"
    public static let volume = "/remoteapp/mobile/broadcast/ui_service/volume"
    public static let volumeChange = "/remoteapp/mobile/broadcast/platform_service/actions/volumechange"

    /// The payload of `connect`.
    public static let connectPayload = #"{"app_version":2,"connect_result":0,"device_type":"Mobile App"}"#

    /// The PIN goes as a number, not as text.
    public static func pinPayload(_ pin: String) -> String? {
        let t = pin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count == 4, t.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(t) else { return nil }
        return "{\"authNum\":\(n)}"
    }

    /// Asks for a token: the first one after the PIN (`refreshToken` blank), or a new one for a refresh token.
    public static func tokenPayload(_ refreshToken: String) -> String { Json.text(["refreshtoken": refreshToken]) }

    /// The TV's own input id, as its source list gives it (`HDMI2`); never a number.
    public static func sourcePayload(_ sourceId: String) -> String { Json.text(["sourceid": sourceId]) }
}

/// The remote keys the app sends (`code` is the payload of `sendkey`).
public enum VidaaKey: String, CaseIterable {
    case power = "KEY_POWER"
    case up = "KEY_UP"
    case down = "KEY_DOWN"
    case left = "KEY_LEFT"
    case right = "KEY_RIGHT"
    case ok = "KEY_OK"
    case back = "KEY_RETURNS"
    case home = "KEY_HOME"
    case menu = "KEY_MENU"
    /// Closes a menu; the TV then announces its input again.
    case exit = "KEY_EXIT"
    /// Opens the TV's input menu (`KEY_SOURCE` does nothing on the tested TV).
    case input = "KEY_INPUT"
    case volumeUp = "KEY_VOLUMEUP"
    case volumeDown = "KEY_VOLUMEDOWN"
    case mute = "KEY_MUTE"

    public var code: String { rawValue }

    public var label: String {
        switch self {
        case .power: return "Power"
        case .up: return "Up"
        case .down: return "Down"
        case .left: return "Left"
        case .right: return "Right"
        case .ok: return "OK"
        case .back: return "Back"
        case .home: return "Home"
        case .menu: return "Menu"
        case .exit: return "Exit"
        case .input: return "Input"
        case .volumeUp: return "Volume up"
        case .volumeDown: return "Volume down"
        case .mute: return "Mute"
        }
    }
}


public func vidaaLabel(displayName: String, name: String) -> String {
    var d = trimmed(displayName)
    if d.hasSuffix("▶") { d = trimmed(String(d.dropLast())) }
    return d.isEmpty ? trimmed(name) : d
}

/// One of the TV's inputs. `displayName` is the label the user set on the TV ("Console"); `name` the plain one.
public struct VidaaSource: Equatable, Hashable {
    public let id: String
    public let name: String
    public let displayName: String
    public init(id: String, name: String, displayName: String) { self.id = id; self.name = name; self.displayName = displayName }

    /// What the app shows: the user's label, else the plain name. The tuner's label ends in "▶" on the TV; not here.
    public var label: String {
        let l = vidaaLabel(displayName: displayName, name: name)
        return l.isEmpty ? id : l
    }
}

/// A JSON value from a payload; the TV sometimes wraps its JSON in a JSON string.
private func vidaaJson(_ payload: String) -> Any? {
    let v = Json.parse(payload)
    if let s = v as? String { return Json.parse(s) }
    return v
}

private func vidaaObject(_ payload: String) -> JsonObject? { (vidaaJson(payload) as? [String: Any]).map(JsonObject.init) }

/// The TV's inputs from a `sourcelist` answer, numbered ones in port order; entries without an id are dropped.
public func vidaaSources(_ payload: String) -> [VidaaSource] {
    guard let a = vidaaJson(payload) as? [Any] else { return [] }
    var seen = Set<String>()
    return inPortOrder(a.compactMap { item -> VidaaSource? in
        guard let o = (item as? [String: Any]).map(JsonObject.init) else { return nil }
        let id = trimmed(o.optString("sourceid"))
        guard !id.isEmpty, seen.insert(id).inserted else { return nil }
        return VidaaSource(id: id, name: trimmed(o.optString("sourcename")), displayName: trimmed(o.optString("displayname")))
    })
}

/// An id that ends in a number (`HDMI2`): what stands before it, and the number. Nil for any other id.
private func numberedId(_ id: String) -> (prefix: String, number: Int)? {
    let scalars = Array(id.unicodeScalars)
    var start = scalars.count
    while start > 0, scalars[start - 1].value >= 48, scalars[start - 1].value <= 57 { start -= 1 }
    let count = scalars.count - start
    if count == 0 || count > 6 { return nil }
    var prefix = String.UnicodeScalarView()
    prefix.append(contentsOf: scalars[..<start])
    return (String(prefix), scalars[start...].reduce(0) { $0 * 10 + Int($1.value) - 48 })
}

/// The TV lists its HDMI ports in an order of its own (`HDMI2` before `HDMI1` on the tested TV). Inputs that differ
/// only in their number are put in the order of that number, in the places they already had; the rest stays.
private func inPortOrder(_ sources: [VidaaSource]) -> [VidaaSource] {
    var out = sources
    var groups: [String: [(index: Int, number: Int)]] = [:]
    for (i, s) in sources.enumerated() {
        if let n = numberedId(s.id) { groups[n.prefix, default: []].append((i, n.number)) }
    }
    for group in groups.values {
        // Ids are distinct, but "HDMI1" and "HDMI01" share a number: keep their order.
        let sorted = group.enumerated().sorted { ($0.element.number, $0.offset) < ($1.element.number, $1.offset) }.map(\.element)
        for (n, slot) in group.enumerated() { out[slot.index] = sources[sorted[n].index] }
    }
    return out
}

/// What the TV last reported; nil = not reported yet. Nothing here is assumed from a key the app sent (AGENTS.md:
/// show real state).
public struct VidaaTvState: Equatable {
    /// False while the TV is in quick-start standby (screen dark, network still up); true after any other state.
    public var on: Bool?
    /// The input in use; nil while an app or the tuner is on screen, or nothing was reported.
    public var sourceId: String?
    /// What is on screen, for the status line: the input's label or the app's name.
    public var showing: String?
    public var volume: Int?
    public var muted: Bool?
    public var sources: [VidaaSource]

    public init(on: Bool? = nil, sourceId: String? = nil, showing: String? = nil, volume: Int? = nil, muted: Bool? = nil, sources: [VidaaSource] = []) {
        self.on = on; self.sourceId = sourceId; self.showing = showing; self.volume = volume; self.muted = muted; self.sources = sources
    }

    /// The state after the TV's message `payload` on `topic`; messages that say nothing about it change nothing.
    public func apply(topic: String, payload: String) -> VidaaTvState {
        if topic == VidaaTopics.state { return vidaaObject(payload).map(state) ?? self }
        if topic == VidaaTopics.volume || topic == VidaaTopics.volumeChange { return vidaaObject(payload).map(volume) ?? self }
        if topic.hasSuffix("/ui_service/data/sourcelist") {
            let list = vidaaSources(payload)
            if list.isEmpty { return self }
            var next = self
            next.sources = list
            return next
        }
        return self
    }

    private func state(_ o: JsonObject) -> VidaaTvState {
        var next = self
        let type = o.optString("statetype")
        switch type {
        case "": return self
        case "fake_sleep_0": next.on = false
        case "sourceswitch":
            let id = trimmed(o.optString("sourceid"))
            let label = vidaaLabel(displayName: o.optString("displayname"), name: o.optString("sourcename"))
            next.on = true
            next.sourceId = id.isEmpty ? nil : id
            next.showing = !label.isEmpty ? label : id.isEmpty ? nil : id
        // An app or the tuner took the screen: no input is "in use" any more.
        case "app", "livetv", "mediadmp":
            let name = trimmed(o.optString("name"))
            next.on = true
            next.sourceId = nil
            next.showing = !name.isEmpty ? name : type == "livetv" ? "Live TV" : nil
        // Menus over the picture (remote_launcher: the input menu) and anything else: the TV is on, the rest stays.
        default: next.on = true
        }
        return next
    }

    /// `volume_type` 0 carries the level, 2 the mute state (1 = muted).
    private func volume(_ o: JsonObject) -> VidaaTvState {
        guard o.has("volume_value") else { return self }
        let value = o.optInt("volume_value", -1)
        var next = self
        switch o.optInt("volume_type", 0) {
        case 0:
            guard (0...100).contains(value) else { return self }
            next.volume = value
        case 2: next.muted = value == 1
        default: return self
        }
        return next
    }
}

/// The TV's answer to the PIN: true = accepted, false = refused, nil = `topic` is not that answer.
public func vidaaPinAccepted(topic: String, payload: String) -> Bool? {
    guard topic.hasSuffix("/ui_service/data/authentication") || topic.hasSuffix("/ui_service/data/authenticationcode") else { return nil }
    guard let o = vidaaObject(payload), o.has("result") else { return nil }
    return o.optInt("result", 0) == 1
}

/// The tokens the TV issued; times are seconds since 1970. Credentials: stored in the Keychain, never logged or shared.
public struct VidaaToken: Equatable, CustomStringConvertible {
    public let access: String
    public let refresh: String
    public let accessUntil: Int64
    public let refreshUntil: Int64
    public init(access: String, refresh: String, accessUntil: Int64, refreshUntil: Int64) {
        self.access = access; self.refresh = refresh; self.accessUntil = accessUntil; self.refreshUntil = refreshUntil
    }
    public var description: String { "VidaaToken(***)" }
}

/// The tokens from a `tokenissuance` message received at `now`; nil when `topic` or the payload is something else.
public func vidaaToken(topic: String, payload: String, now: Int64) -> VidaaToken? {
    guard topic.hasSuffix("/platform_service/data/tokenissuance"), let o = vidaaObject(payload) else { return nil }
    let access = o.optString("accesstoken")
    guard !access.isEmpty else { return nil }
    let day: Int64 = 24 * 60 * 60
    return VidaaToken(
        access: access, refresh: o.optString("refreshtoken"),
        accessUntil: now + Int64(min(max(o.optInt("accesstoken_duration_day", 7), 0), 3650)) * day,
        refreshUntil: now + Int64(min(max(o.optInt("refreshtoken_duration_day", 30), 0), 3650)) * day
    )
}

/// Which password a paired client connects with.
public enum VidaaTokenState: String {
    /// The access token.
    case valid
    /// The refresh token, then ask for new tokens.
    case refresh
    /// Both ran out: pair again.
    case expired
}

/// This phone's pairing with the TV: the login it paired with, the tokens, and the TV's certificate (`pin`, SHA-256,
/// hex) so that only that TV is talked to afterwards. Stored in the Keychain; never shared (docs/SHARING.md).
public struct VidaaPairing: Equatable, CustomStringConvertible {
    public let clientId: String
    public let username: String
    public var token: VidaaToken
    public let pin: String
    public init(clientId: String, username: String, token: VidaaToken, pin: String) {
        self.clientId = clientId; self.username = username; self.token = token; self.pin = pin
    }

    /// A token counts as run out five minutes early.
    public func tokenState(now: Int64) -> VidaaTokenState {
        if now <= token.accessUntil - 300 { return .valid }
        if !token.refresh.isEmpty && now <= token.refreshUntil - 300 { return .refresh }
        return .expired
    }

    public var description: String { "VidaaPairing(\(clientId), ***)" }

    public func toJson() -> String {
        Json.text([
            "clientId": clientId, "username": username, "access": token.access, "refresh": token.refresh,
            "accessUntil": token.accessUntil, "refreshUntil": token.refreshUntil, "pin": pin,
        ] as [String: Any])
    }

    /// Nil when anything needed is missing.
    public static func fromJson(_ text: String?) -> VidaaPairing? {
        guard let text, let o = JsonObject(text: text) else { return nil }
        let clientId = o.optString("clientId"), username = o.optString("username"), access = o.optString("access"), pin = o.optString("pin")
        if clientId.isEmpty || username.isEmpty || access.isEmpty || pin.isEmpty { return nil }
        func long(_ key: String) -> Int64 { o.optDouble(key).map { Int64($0) } ?? 0 }
        return VidaaPairing(clientId: clientId, username: username,
                            token: VidaaToken(access: access, refresh: o.optString("refresh"), accessUntil: long("accessUntil"), refreshUntil: long("refreshUntil")), pin: pin)
    }
}

/// The client certificate and its private key the TV asks for (Hisense's own, imported by the user from a file; it is
/// never part of the app or the repo, AGENTS.md). `certificate` is DER, `key` PKCS#8 DER. A credential.
public struct VidaaIdentity: Equatable, CustomStringConvertible {
    public let certificate: [UInt8]
    public let key: [UInt8]
    public init(certificate: [UInt8], key: [UInt8]) { self.certificate = certificate; self.key = key }
    public var description: String { "VidaaIdentity(***)" }

    public func toJson() -> String {
        Json.text(["cert": Data(certificate).base64EncodedString(), "key": Data(key).base64EncodedString()])
    }

    public static func fromJson(_ text: String?) -> VidaaIdentity? {
        guard let text, let o = JsonObject(text: text),
              let cert = Data(base64Encoded: o.optString("cert")), let key = Data(base64Encoded: o.optString("key")),
              !cert.isEmpty, !key.isEmpty else { return nil }
        return VidaaIdentity(certificate: Array(cert), key: Array(key))
    }

    /// Reads PEM text holding one certificate and one private key (one file, or the two files one after the other;
    /// text around the blocks is ignored). The key may be PKCS#8 (`PRIVATE KEY`) or PKCS#1 (`RSA PRIVATE KEY`).
    public static func fromPem(_ text: String) throws -> VidaaIdentity {
        var blocks: [(String, [UInt8])] = []
        if let re = try? NSRegularExpression(pattern: #"-----BEGIN ([A-Z0-9 ]+)-----(.*?)-----END \1-----"#, options: [.dotMatchesLineSeparators]) {
            let ns = text as NSString
            for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                let body = ns.substring(with: m.range(at: 2))
                blocks.append((ns.substring(with: m.range(at: 1)), Data(base64Encoded: body, options: [.ignoreUnknownCharacters]).map { Array($0) } ?? []))
            }
        }
        if blocks.contains(where: { $0.0 == "ENCRYPTED PRIVATE KEY" }) { throw VidaaError("The private key is password-protected. Export it without a password.") }
        let certs = blocks.filter { $0.0 == "CERTIFICATE" }
        let keys = blocks.filter { $0.0 == "PRIVATE KEY" || $0.0 == "RSA PRIVATE KEY" }
        if certs.isEmpty && keys.isEmpty { throw VidaaError("No certificate found. Choose the PEM file with the certificate and its private key.") }
        if certs.isEmpty { throw VidaaError("The private key is there, the certificate is missing. Choose both files.") }
        if keys.isEmpty { throw VidaaError("The certificate is there, its private key is missing. Choose both files.") }
        if certs.count > 1 || keys.count > 1 { throw VidaaError("More than one certificate or key. Choose one of each.") }
        let (kind, key) = keys[0]
        if certs[0].1.isEmpty || key.isEmpty { throw VidaaError("The file is damaged.") }
        return VidaaIdentity(certificate: certs[0].1, key: kind == "RSA PRIVATE KEY" ? Der.pkcs8FromRsa(key) : key)
    }
}

/// Just enough DER to wrap an RSA key (PKCS#1) into PKCS#8 and back; iOS wants the first, Android the second.
public enum Der {
    /// `SEQUENCE { 0, SEQUENCE { rsaEncryption, NULL }, OCTET STRING { key } }`.
    private static let rsaAlgorithm: [UInt8] = [0x30, 0x0D, 0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01, 0x05, 0x00]

    public static func pkcs8FromRsa(_ rsa: [UInt8]) -> [UInt8] { tlv(0x30, [0x02, 0x01, 0x00] + rsaAlgorithm + tlv(0x04, rsa)) }

    /// The PKCS#1 key inside a PKCS#8 RSA key; nil when `pkcs8` is not one.
    public static func rsaFromPkcs8(_ pkcs8: [UInt8]) -> [UInt8]? {
        guard let outer = read(pkcs8, 0), outer.tag == 0x30,
              let version = read(pkcs8, outer.start), version.tag == 0x02,
              let algorithm = read(pkcs8, version.end), algorithm.tag == 0x30,
              Array(pkcs8[version.end..<algorithm.end]) == rsaAlgorithm,
              let key = read(pkcs8, algorithm.end), key.tag == 0x04 else { return nil }
        return Array(pkcs8[key.start..<key.end])
    }

    private static func read(_ d: [UInt8], _ at: Int) -> (tag: Int, start: Int, end: Int)? {
        if at + 2 > d.count { return nil }
        let first = Int(d[at + 1])
        var start = at + 2
        var length = first
        if first & 0x80 != 0 {
            let n = first & 0x7F
            if n == 0 || n > 3 || start + n > d.count { return nil }
            length = 0
            for _ in 0..<n {
                length = length << 8 | Int(d[start])
                start += 1
            }
        }
        if start + length > d.count { return nil }
        return (Int(d[at]), start, start + length)
    }

    private static func tlv(_ tag: UInt8, _ content: [UInt8]) -> [UInt8] {
        let n = content.count
        let length: [UInt8] = n < 0x80 ? [UInt8(n)] : n < 0x100 ? [0x81, UInt8(n)] : [0x82, UInt8(n >> 8), UInt8(n & 0xFF)]
        return [tag] + length + content
    }
}
