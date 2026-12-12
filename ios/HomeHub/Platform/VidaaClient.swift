import Foundation
import Network
import Security
import HomeHubCore

/// The TV answered CONNECT with a refusal: a wrong login, or a token it no longer knows.
struct VidaaRefusedError: Error, LocalizedError {
    let code: Int
    var errorDescription: String? { "the TV refused the login (code \(code))" }
}

/// The imported client certificate as a Keychain identity. iOS only hands a `SecIdentity` out of the Keychain, so the
/// key and the certificate are stored there under their own label and tag (not the Android TV stick's, `Identity`);
/// what was imported stays in `SecretStore`, these two items are made from it and removed with it.
enum VidaaKeychain {
    private static let label = "homehub-vidaa-client"
    private static let tag = Data("io.github.mikachu1302.homehub.vidaa.client".utf8)
    private static let lock = NSLock()

    /// The identity for `certificate` and `key`, stored on first use (or when another certificate was there).
    static func identity(certificate: SecCertificate, key: SecKey) throws -> SecIdentity {
        lock.lock()
        defer { lock.unlock() }
        let der = SecCertificateCopyData(certificate) as Data
        if let existing = find(der) { return existing }
        removeItems()
        let keyStatus = SecItemAdd([
            kSecClass as String: kSecClassKey,
            kSecValueRef as String: key,
            kSecAttrApplicationTag as String: tag,
            kSecAttrLabel as String: label,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ] as CFDictionary, nil)
        let certStatus = SecItemAdd([
            kSecClass as String: kSecClassCertificate,
            kSecValueRef as String: certificate,
            kSecAttrLabel as String: label,
        ] as CFDictionary, nil)
        let stored = [errSecSuccess, errSecDuplicateItem]
        guard stored.contains(keyStatus), stored.contains(certStatus), let created = find(der) else {
            removeItems()
            throw VidaaError("The certificate could not be stored in the iPhone's Keychain.")
        }
        return created
    }

    /// Takes the key and the certificate out of the Keychain again ("Remove" in Settings > TV).
    static func remove() {
        lock.lock()
        defer { lock.unlock() }
        removeItems()
    }

    private static func removeItems() {
        SecItemDelete([kSecClass as String: kSecClassKey, kSecAttrApplicationTag as String: tag] as CFDictionary)
        SecItemDelete([kSecClass as String: kSecClassCertificate, kSecAttrLabel as String: label] as CFDictionary)
    }

    /// The identity whose certificate is exactly `der`: looked for under our label first, then among all of the app's
    /// (a certificate that was already stored keeps the label it had).
    private static func find(_ der: Data) -> SecIdentity? {
        identities(labelled: true).first { certificateData($0) == der } ?? identities(labelled: false).first { certificateData($0) == der }
    }

    private static func identities(labelled: Bool) -> [SecIdentity] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassIdentity,
            kSecReturnRef as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        if labelled { query[kSecAttrLabel as String] = label }
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let list = item as? [AnyObject] else { return [] }
        return list.map { $0 as! SecIdentity }
    }

    private static func certificateData(_ identity: SecIdentity) -> Data? {
        var certificate: SecCertificate?
        guard SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess, let certificate else { return nil }
        return SecCertificateCopyData(certificate) as Data
    }
}

/// TLS to the Hisense TV's remote port with the imported client certificate (`VidaaIdentity`; docs/PROTOCOLS.md).
/// Building it checks the import: a certificate and an RSA key that belong together.
struct VidaaTls {
    let certificate: SecCertificate
    private let identity: SecIdentity

    init(_ imported: VidaaIdentity) throws {
        let parts = try Self.check(imported)
        certificate = parts.certificate
        identity = try VidaaKeychain.identity(certificate: parts.certificate, key: parts.key)
    }

    /// The certificate and the key of an import, or why it cannot be used (`VidaaError`). Touches no Keychain.
    static func check(_ imported: VidaaIdentity) throws -> (certificate: SecCertificate, key: SecKey) {
        guard let certificate = SecCertificateCreateWithData(nil, Data(imported.certificate) as CFData) else {
            throw VidaaError("The certificate in the file cannot be read.")
        }
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
        ]
        // iOS reads an RSA key as PKCS#1; the import holds it as PKCS#8, like Android.
        guard let rsa = Der.rsaFromPkcs8(imported.key),
              let key = SecKeyCreateWithData(Data(rsa) as CFData, attributes as CFDictionary, nil) else {
            throw VidaaError("The private key in the file cannot be read (an RSA key is needed).")
        }
        guard let ours = SecKeyCopyPublicKey(key).flatMap(keyData), let theirs = SecCertificateCopyKey(certificate).flatMap(keyData), ours == theirs else {
            throw VidaaError("The private key does not belong to the certificate.")
        }
        return (certificate, key)
    }

    private static func keyData(_ key: SecKey) -> Data? { SecKeyCopyExternalRepresentation(key, nil) as Data? }

    /// Opens the connection. The TV's own certificate is self-signed, so there is no CA to check: `pin` nil accepts
    /// any (pairing, which records it), otherwise only the certificate with that SHA-256 (hex) is accepted
    /// (`PinMismatchError`). The host is resolved first and must be on the LAN (AGENTS.md).
    func open(host: String, pin: String?, port: Int = VIDAA_PORT, timeout: TimeInterval = 5) async throws -> TLSConnection {
        let address = try await LanHttp.resolveLan(host)
        let connection = try TLSConnection(host: address, port: UInt16(clamping: port), pin: pin, identity: identity)
        try await connection.connect(timeout: timeout)
        return connection
    }

    static func fingerprint(_ certificate: Data) -> String { SHA256.hex([UInt8](certificate)) }
}

/// An open connection to the TV and the fingerprint of the certificate it showed.
struct VidaaLink {
    let connection: TLSConnection
    let pin: String
}

/// Checks the import, resolves the TV's address (LAN only) and connects. Not on the main actor: the Keychain and the
/// handshake take a moment.
func openVidaaLink(identity: VidaaIdentity, host: String, pin: String?) async throws -> VidaaLink {
    let connection = try await VidaaTls(identity).open(host: host, pin: pin)
    guard let certificate = connection.serverCertificate else {
        connection.close()
        throw ConnectionError(message: "no certificate from the TV")
    }
    return VidaaLink(connection: connection, pin: VidaaTls.fingerprint(certificate))
}

/// One line about an imported certificate (its name and end date); nil when it cannot be read.
func vidaaCertificateLine(_ identity: VidaaIdentity) -> String? {
    guard let certificate = SecCertificateCreateWithData(nil, Data(identity.certificate) as CFData) else { return nil }
    let name = (SecCertificateCopySubjectSummary(certificate) as String?) ?? "Certificate"
    guard let end = certificateEnd(identity.certificate) else { return name }
    return "\(name) · valid until \(end)"
}

/// `notAfter` of an X.509 certificate as `yyyy-MM-dd` (iOS has no call for it): the second time in the validity, the
/// fifth field of the part that is signed (after the version, when there is one).
func certificateEnd(_ der: [UInt8]) -> String? {
    func read(_ at: Int) -> (tag: UInt8, start: Int, end: Int)? {
        guard at + 2 <= der.count else { return nil }
        var start = at + 2
        var length = Int(der[at + 1])
        if length & 0x80 != 0 {
            let n = length & 0x7F
            guard n > 0, n <= 3, start + n <= der.count else { return nil }
            length = 0
            for _ in 0..<n {
                length = length << 8 | Int(der[start])
                start += 1
            }
        }
        guard start + length <= der.count else { return nil }
        return (der[at], start, start + length)
    }
    guard let outer = read(0), outer.tag == 0x30, let tbs = read(outer.start), tbs.tag == 0x30, var field = read(tbs.start) else { return nil }
    if field.tag == 0xA0 { // the version
        guard let next = read(field.end) else { return nil }
        field = next
    }
    // serial number, signature algorithm, issuer, then the validity
    for _ in 0..<3 {
        guard let next = read(field.end) else { return nil }
        field = next
    }
    guard field.tag == 0x30, let notBefore = read(field.start), let notAfter = read(notBefore.end) else { return nil }
    let text = String(decoding: der[notAfter.start..<notAfter.end], as: UTF8.self)
    let digits = Array(text.prefix { $0.isASCII && $0.isNumber })
    switch notAfter.tag {
    case 0x17: // UTCTime, two-digit year
        guard digits.count >= 6, let year = Int(String(digits[0..<2])) else { return nil }
        return "\(year < 50 ? 2000 + year : 1900 + year)-\(String(digits[2..<4]))-\(String(digits[4..<6]))"
    case 0x18: // GeneralizedTime
        guard digits.count >= 8 else { return nil }
        return "\(String(digits[0..<4]))-\(String(digits[4..<6]))-\(String(digits[6..<8]))"
    default:
        return nil
    }
}

/// One MQTT session with the TV over an open `link` (TLS in the app, a plain loopback connection in the tests).
/// `open` logs in and subscribes, or throws (`VidaaRefusedError` when the TV refuses the login). Then `onMessage` gets
/// every message from the TV, in order, on the reader's task, and `onClosed` is called once when the session ends,
/// whoever ended it. A ping every 25 s keeps it open; a TV that is silent for 75 s counts as gone.
final class VidaaSession {
    let topics: VidaaTopics
    private let link: ByteLink
    private let lock = NSLock()
    private var closed = false
    private var lastReceived = Date()
    private var tasks: [Task<Void, Never>] = []
    private let onMessage: (_ topic: String, _ payload: String) -> Void
    private let onClosed: () -> Void

    private static let keepAliveSeconds = 60

    static func open(
        link: ByteLink, login: VidaaLogin, connectTimeout: TimeInterval = 8, pingEvery: TimeInterval = 25, silence: TimeInterval = 75,
        onMessage: @escaping (_ topic: String, _ payload: String) -> Void, onClosed: @escaping () -> Void
    ) async throws -> VidaaSession {
        // A TV that accepts the connection and then says nothing is given up after `connectTimeout`.
        let late = OnceFlag()
        let deadline = Task {
            try? await Task.sleep(nanoseconds: UInt64(connectTimeout * 1_000_000_000))
            if !Task.isCancelled && late.claim() { link.close() }
        }
        defer { deadline.cancel() }
        do {
            var reader = MqttReader()
            link.send(Mqtt.connect(clientId: login.clientId, username: login.username, password: login.password, keepAliveSeconds: keepAliveSeconds))
            var early = [MqttPacket]()
            while early.isEmpty { early = try reader.feed(try await link.receive()) }
            guard late.claim() else { throw ConnectionError(message: "The TV did not answer") }
            guard case .connAck(let code) = early[0] else { throw ConnectionError(message: "unexpected answer from the TV") }
            if code != 0 { throw VidaaRefusedError(code: code) }
            let session = VidaaSession(link, VidaaTopics(login.clientId), onMessage, onClosed)
            for (i, topic) in session.topics.subscriptions.enumerated() { link.send(Mqtt.subscribe(packetId: i + 1, topic: topic)) }
            session.start(reader, Array(early.dropFirst()), pingEvery: pingEvery, silence: silence)
            return session
        } catch {
            link.close()
            if let e = error as? MqttError { throw ConnectionError(message: e.message) }
            throw error
        }
    }

    private init(_ link: ByteLink, _ topics: VidaaTopics, _ onMessage: @escaping (String, String) -> Void, _ onClosed: @escaping () -> Void) {
        self.link = link
        self.topics = topics
        self.onMessage = onMessage
        self.onClosed = onClosed
    }

    private var isClosed: Bool { lock.locked { closed } }

    private func start(_ reader: MqttReader, _ early: [MqttPacket], pingEvery: TimeInterval, silence: TimeInterval) {
        // Both tasks keep the session alive until it ends, so it ends (and says so) even when nobody holds it.
        let reading = Task { await self.read(reader, early) }
        let pinging = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(pingEvery * 1_000_000_000))
                guard !self.isClosed, !Task.isCancelled else { return }
                if Date().timeIntervalSince(self.lock.locked { self.lastReceived }) > silence {
                    self.end()
                    return
                }
                self.link.send(Mqtt.pingReq)
            }
        }
        lock.locked { tasks = [reading, pinging] }
        // The session may have ended before the tasks were noted down.
        if isClosed { [reading, pinging].forEach { $0.cancel() } }
    }

    private func read(_ reader: MqttReader, _ early: [MqttPacket]) async {
        var reader = reader
        early.forEach(deliver)
        do {
            while !isClosed {
                let bytes = try await link.receive()
                lock.locked { lastReceived = Date() }
                try reader.feed(bytes).forEach(deliver)
            }
        } catch {
            // Closed or a malformed stream: the session is over either way.
        }
        end()
    }

    private func deliver(_ packet: MqttPacket) {
        if case .publish(let topic, let payload) = packet, !isClosed { onMessage(topic, payload) }
    }

    /// Sends `payload` to `topic`; throws when the session is gone.
    func publish(_ topic: String, _ payload: String) throws {
        if isClosed { throw ConnectionError(message: "not connected") }
        link.send(Mqtt.publish(topic: topic, payload: payload))
    }

    /// True for the one caller that ends the session.
    private func claimEnd() -> Bool {
        lock.locked { () -> Bool in
            if closed { return false }
            closed = true
            return true
        }
    }

    private func finish() {
        lock.locked { tasks }.forEach { $0.cancel() }
        onClosed()
    }

    private func end() {
        guard claimEnd() else { return }
        link.close()
        finish()
    }

    func close() {
        guard claimEnd() else { return }
        link.sendThenClose(Mqtt.disconnect)
        finish()
    }
}
