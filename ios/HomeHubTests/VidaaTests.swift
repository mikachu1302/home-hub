import XCTest
import Network
import Security
@testable import HomeHub
import HomeHubCore

// The Hisense TV's remote protocol against a fake TV on this device's loopback interface (Android: VidaaSessionTest).
// Logins, payloads, certificates and keys are made up; nothing here is Hisense's.

/// A fake TV: reads and writes MQTT with its own code, not the app's, and answers like the real TV did. Plain TCP for
/// the session's logic; with `tls` it asks for a client certificate and remembers the one it was shown.
private final class FakeMqttTv {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "fake-mqtt-tv")
    private let code: UInt8
    private let script: (NWConnection) -> Void
    /// What the fake TV received: "connect <client> <user> <password>", "subscribe <topic>", "publish <topic> <payload>",
    /// "ping", "disconnect".
    let received = Locked<[String]>([])
    let clientCertificate = Locked<Data?>(nil)
    var port: UInt16 { listener.port?.rawValue ?? 0 }

    /// Answers CONNECT with `code`, then runs `script` once all seven subscriptions are in. `hangUp`: closes instead.
    init(code: UInt8 = 0, tls: Bool = false, hangUp: Bool = false, script: @escaping (NWConnection) -> Void = { _ in }) throws {
        self.code = code
        self.script = script
        let parameters: NWParameters
        if tls {
            let shown = clientCertificate
            let options = NWProtocolTLS.Options()
            let sec = options.securityProtocolOptions
            // The fake TV's own certificate: the phone's identity for the stick, as the other TLS tests use.
            sec_protocol_options_set_local_identity(sec, sec_identity_create(try Identity.identity())!)
            sec_protocol_options_set_peer_authentication_required(sec, true)
            sec_protocol_options_set_verify_block(sec, { _, trust, complete in
                let secTrust = sec_trust_copy_ref(trust).takeRetainedValue()
                if let chain = SecTrustCopyCertificateChain(secTrust) as? [SecCertificate], let leaf = chain.first {
                    shown.mutate { $0 = SecCertificateCopyData(leaf) as Data }
                }
                complete(true)
            }, DispatchQueue(label: "fake-mqtt-tv-handshake"))
            parameters = NWParameters(tls: options, tcp: NWProtocolTCP.Options())
        } else {
            parameters = NWParameters.tcp
        }
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: self.queue)
            if hangUp { connection.cancel() } else { self.serve(connection) }
        }
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.start(queue: queue)
        _ = ready.wait(timeout: .now() + 5)
    }

    func stop() { listener.cancel() }

    private func serve(_ connection: NWConnection) {
        var buffer = [UInt8]()
        var subscriptions = 0
        func text(_ body: [UInt8], _ at: inout Int) -> String {
            let length = Int(body[at]) << 8 | Int(body[at + 1])
            defer { at += 2 + length }
            return String(decoding: body[(at + 2)..<(at + 2 + length)], as: UTF8.self)
        }
        func handle(_ header: UInt8, _ body: [UInt8]) {
            switch header >> 4 {
            case 1:
                var at = 10 // "MQTT", level, flags, keep-alive
                let client = text(body, &at), user = text(body, &at), password = text(body, &at)
                received.mutate { $0.append("connect \(client) \(user) \(password)") }
                connection.send(content: Data([0x20, 2, 0, code]), completion: .idempotent)
                if code != 0 { connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .idempotent) }
            case 8:
                var at = 2
                let topic = text(body, &at)
                received.mutate { $0.append("subscribe \(topic)") }
                connection.send(content: Data([0x90, 3, body[0], body[1], 0]), completion: .idempotent)
                subscriptions += 1
                if subscriptions == 7 { script(connection) }
            case 3:
                var at = 0
                let topic = text(body, &at)
                received.mutate { $0.append("publish \(topic) " + String(decoding: body[at...], as: UTF8.self)) }
            case 12:
                received.mutate { $0.append("ping") }
                connection.send(content: Data([0xD0, 0]), completion: .idempotent)
            case 14:
                received.mutate { $0.append("disconnect") }
            default:
                break
            }
        }
        func packets() {
            while buffer.count >= 2 {
                var length = 0, used = 1, complete = false
                while used < buffer.count && used <= 4 {
                    let b = Int(buffer[used])
                    length |= (b & 0x7F) << (7 * (used - 1))
                    used += 1
                    if b & 0x80 == 0 { complete = true; break }
                }
                guard complete, buffer.count >= used + length else { return }
                let header = buffer[0], body = Array(buffer[used..<(used + length)])
                buffer.removeFirst(used + length)
                handle(header, body)
            }
        }
        func read() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, done, error in
                if let data { buffer += data }
                packets()
                if error == nil && !done { read() }
            }
        }
        read()
    }
}

/// A plain TCP connection to the fake TV, in place of the app's TLS connection.
private final class PlainLink: ByteLink {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "plain-link")

    init(port: UInt16) async throws {
        let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        self.connection = connection
        let once = OnceFlag()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: if once.claim() { continuation.resume() }
                case .failed(let error), .waiting(let error): if once.claim() { continuation.resume(throwing: error) }
                default: break
                }
            }
            connection.start(queue: queue)
        }
    }

    func send(_ bytes: [UInt8]) { connection.send(content: Data(bytes), completion: .idempotent) }

    func sendThenClose(_ bytes: [UInt8]) {
        connection.send(content: Data(bytes), completion: .contentProcessed { [connection] _ in connection.cancel() })
    }

    func receive() async throws -> [UInt8] {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[UInt8], Error>) in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, complete, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let data, !data.isEmpty {
                    continuation.resume(returning: [UInt8](data))
                } else if complete {
                    continuation.resume(throwing: ConnectionError(message: "closed"))
                } else {
                    continuation.resume(returning: [])
                }
            }
        }
    }

    func close() { connection.cancel() }
}

private func mqttMessage(_ topic: String, _ payload: String) -> [UInt8] {
    let body = [0, UInt8(topic.utf8.count)] + Array(topic.utf8) + Array(payload.utf8)
    precondition(body.count < 128)
    return [0x30, UInt8(body.count)] + body
}

/// A made-up client certificate with its key, as an import would hold them (the key as PKCS#8).
private func madeUpIdentity(_ name: String = "made-up remote") throws -> VidaaIdentity {
    let attributes: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits as String: 2048]
    let key = try XCTUnwrap(SecKeyCreateRandomKey(attributes as CFDictionary, nil))
    let publicKey = try XCTUnwrap(SecKeyCopyPublicKey(key))
    let publicData = try XCTUnwrap(SecKeyCopyExternalRepresentation(publicKey, nil) as Data?)
    let keyData = try XCTUnwrap(SecKeyCopyExternalRepresentation(key, nil) as Data?)
    let tbs = DER.tbsCertificate(commonName: name, publicKeyPKCS1: [UInt8](publicData), serial: [0x01, 0x23, 0x45, 0x67],
                                 notBefore: Date(timeIntervalSince1970: 1_700_000_000), notAfter: Date(timeIntervalSince1970: 1_900_000_000))
    let signature = try XCTUnwrap(SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, Data(tbs) as CFData, nil) as Data?)
    return VidaaIdentity(certificate: DER.certificate(tbs: tbs, signature: [UInt8](signature)), key: Der.pkcs8FromRsa([UInt8](keyData)))
}

final class VidaaSessionTests: XCTestCase {
    private let login = VidaaLogin(clientId: "02:00:00:AA:BB:01$his$20738C_vidaacommon_001", username: "his$1", password: "made-up-password")

    func testLogsInSubscribesAndHearsTheTv() async throws {
        let topics = VidaaTopics(login.clientId)
        let tv = try FakeMqttTv { connection in
            // Two packets in one write, the second cut in half: the reader must put them together.
            let all = mqttMessage(VidaaTopics.state, #"{"statetype":"sourceswitch","sourceid":"HDMI1","displayname":"Console"}"#)
                + mqttMessage(VidaaTopics.volumeChange, #"{"volume_type":0,"volume_value":46}"#)
            connection.send(content: Data(all.dropLast(5)), completion: .idempotent)
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { connection.send(content: Data(all.suffix(5)), completion: .idempotent) }
        }
        defer { tv.stop() }
        let state = Locked(VidaaTvState())
        let heard = Locked(0)
        let closed = Locked(0)
        let session = try await VidaaSession.open(link: try await PlainLink(port: tv.port), login: login, onMessage: { topic, payload in
            state.mutate { $0 = $0.apply(topic: topic, payload: payload) }
            heard.mutate { $0 += 1 }
        }, onClosed: { closed.mutate { $0 += 1 } })

        try await waitUntil { tv.received.value.count >= 8 && heard.value >= 2 }
        XCTAssertEqual(tv.received.value.first, "connect \(login.clientId) \(login.username) \(login.password)")
        XCTAssertEqual(Array(tv.received.value[1...7]), topics.subscriptions.map { "subscribe \($0)" })
        XCTAssertEqual(state.value, VidaaTvState(on: true, sourceId: "HDMI1", showing: "Console", volume: 46))

        try session.publish(session.topics.sendKey, "KEY_OK")
        try session.publish(session.topics.changeSource, VidaaTopics.sourcePayload("HDMI2"))
        try await waitUntil { tv.received.value.count >= 10 }
        XCTAssertEqual(tv.received.value[8], "publish \(topics.sendKey) KEY_OK")
        XCTAssertEqual(tv.received.value[9], "publish \(topics.changeSource) {\"sourceid\":\"HDMI2\"}")

        session.close()
        try await waitUntil { tv.received.value.last == "disconnect" && closed.value == 1 }
        XCTAssertThrowsError(try session.publish(session.topics.sendKey, "KEY_OK"), "a closed session must not send")
        session.close()
        XCTAssertEqual(closed.value, 1, "onClosed is called once")
    }

    func testARefusedLoginSaysSo() async throws {
        let tv = try FakeMqttTv(code: 5)
        defer { tv.stop() }
        do {
            _ = try await VidaaSession.open(link: try await PlainLink(port: tv.port), login: login, onMessage: { _, _ in }, onClosed: {})
            XCTFail("expected a refusal")
        } catch let e as VidaaRefusedError {
            XCTAssertEqual(e.code, 5)
        }
    }

    func testTheTvGoingAwayEndsTheSession() async throws {
        let tv = try FakeMqttTv { $0.cancel() }
        defer { tv.stop() }
        let closed = Locked(0)
        let session = try await VidaaSession.open(link: try await PlainLink(port: tv.port), login: login, onMessage: { _, _ in },
                                                  onClosed: { closed.mutate { $0 += 1 } })
        try await waitUntil { closed.value == 1 }
        XCTAssertThrowsError(try session.publish(session.topics.sendKey, "KEY_OK"))
    }

    func testATvThatHangsUpOrStaysSilentIsAnError() async throws {
        let gone = try FakeMqttTv(hangUp: true)
        defer { gone.stop() }
        do {
            _ = try await VidaaSession.open(link: try await PlainLink(port: gone.port), login: login, onMessage: { _, _ in }, onClosed: {})
            XCTFail("expected an error")
        } catch {
            XCTAssertFalse(error is VidaaRefusedError, "\(error)")
        }
        // Accepts the connection and never answers CONNECT: given up after the connect timeout.
        let silent = try FakeHttpServer { _ in nil }
        defer { silent.stop() }
        let start = Date()
        do {
            _ = try await VidaaSession.open(link: try await PlainLink(port: silent.port), login: login, connectTimeout: 0.5,
                                            onMessage: { _, _ in }, onClosed: {})
            XCTFail("expected a timeout")
        } catch {
            XCTAssertLessThan(Date().timeIntervalSince(start), 5)
        }
    }

    func testPingsKeepItOpenAndSilenceEndsIt() async throws {
        let tv = try FakeMqttTv()
        defer { tv.stop() }
        let closed = Locked(0)
        _ = try await VidaaSession.open(link: try await PlainLink(port: tv.port), login: login, pingEvery: 0.2, silence: 60,
                                        onMessage: { _, _ in }, onClosed: { closed.mutate { $0 += 1 } })
        try await waitUntil { tv.received.value.filter { $0 == "ping" }.count >= 2 }
        XCTAssertEqual(closed.value, 0)
        // With no silence allowed at all, the first check finds the TV quiet for too long: the session ends, once.
        let mute = try FakeMqttTv()
        defer { mute.stop() }
        let gone = Locked(0)
        _ = try await VidaaSession.open(link: try await PlainLink(port: mute.port), login: login, pingEvery: 0.2, silence: 0,
                                        onMessage: { _, _ in }, onClosed: { gone.mutate { $0 += 1 } })
        try await waitUntil { gone.value == 1 }
    }
}

final class VidaaImportTests: XCTestCase {
    override func tearDown() { VidaaKeychain.remove() }

    func testABrokenImportSaysSo() throws {
        // A made-up identity that is no certificate at all: the import says so instead of failing later.
        XCTAssertThrowsError(try VidaaTls.check(VidaaIdentity(certificate: [0x30, 3, 2, 1, 7], key: [0x30, 0]))) {
            XCTAssertEqual(($0 as? VidaaError)?.message, "The certificate in the file cannot be read.")
        }
        let one = try madeUpIdentity(), other = try madeUpIdentity("another made-up remote")
        XCTAssertThrowsError(try VidaaTls.check(VidaaIdentity(certificate: one.certificate, key: [0x30, 0]))) {
            XCTAssertEqual(($0 as? VidaaError)?.message, "The private key in the file cannot be read (an RSA key is needed).")
        }
        XCTAssertThrowsError(try VidaaTls.check(VidaaIdentity(certificate: one.certificate, key: other.key))) {
            XCTAssertEqual(($0 as? VidaaError)?.message, "The private key does not belong to the certificate.")
        }
        XCTAssertNoThrow(try VidaaTls.check(one))
    }

    func testTheCertificateLineNamesItAndItsEnd() throws {
        let identity = try madeUpIdentity()
        XCTAssertEqual(certificateEnd(identity.certificate), "2030-03-17")
        XCTAssertEqual(vidaaCertificateLine(identity), "made-up remote · valid until 2030-03-17")
        XCTAssertNil(certificateEnd([0x30, 3, 2, 1, 7]))
    }

    func testTheImportBecomesAKeychainIdentityAndIsReplacedAndRemoved() throws {
        let first = try madeUpIdentity(), second = try madeUpIdentity("another made-up remote")
        XCTAssertEqual(SecCertificateCopyData(try VidaaTls(first).certificate) as Data, Data(first.certificate))
        XCTAssertNoThrow(try VidaaTls(first), "found again, not stored twice")
        XCTAssertEqual(SecCertificateCopyData(try VidaaTls(second).certificate) as Data, Data(second.certificate))
        // The stick's own identity is another one and stays.
        var stick: SecCertificate?
        SecIdentityCopyCertificate(try Identity.identity(), &stick)
        let stickName = SecCertificateCopySubjectSummary(try XCTUnwrap(stick)) as String?
        XCTAssertEqual(stickName.map { String($0.prefix(8)) }, "homehub-")
        VidaaKeychain.remove()
        XCTAssertNoThrow(try Identity.identity())
    }

    func testThePairingAndTheImportAreStoredAsCredentials() throws {
        let secrets = SecretStore(memory: nil)
        let identity = try madeUpIdentity()
        let pairing = VidaaPairing(clientId: "02:00:00:AA:BB:01$his$20738C_vidaacommon_001", username: "his$1",
                                   token: VidaaToken(access: "made-up-access", refresh: "made-up-refresh", accessUntil: 1_800_000_000, refreshUntil: 1_900_000_000),
                                   pin: String(repeating: "ab", count: 32))
        secrets.vidaaIdentity = identity
        secrets.vidaaPairing = pairing
        XCTAssertEqual(secrets.vidaaIdentity, identity)
        XCTAssertEqual(secrets.vidaaPairing, pairing)
        secrets.vidaaPairing = nil
        XCTAssertNil(secrets.vidaaPairing)
    }
}

/// The whole way the app goes: TLS with the imported certificate, the TV pinned, then the MQTT session.
final class VidaaTlsTests: XCTestCase {
    override func tearDown() { VidaaKeychain.remove() }

    func testTheTvSeesTheImportedCertificateAndIsPinned() async throws {
        let identity = try madeUpIdentity()
        let login = VidaaLogin(clientId: "02:00:00:AA:BB:02$his$20738C_vidaacommon_001", username: "his$2", password: "made-up-password")
        let tv = try FakeMqttTv(tls: true) { connection in
            connection.send(content: Data(mqttMessage(VidaaTopics.volume, #"{"volume_type":2,"volume_value":1}"#)), completion: .idempotent)
        }
        defer { tv.stop() }
        let tls = try VidaaTls(identity)

        // Pairing: any certificate is accepted and its fingerprint recorded.
        let first = try await tls.open(host: "127.0.0.1", pin: nil, port: Int(tv.port), timeout: 60)
        let pin = VidaaTls.fingerprint(try XCTUnwrap(first.serverCertificate))
        // The client is ready before the TV has looked at its certificate.
        try await waitUntil { tv.clientCertificate.value != nil }
        first.close()
        XCTAssertEqual(tv.clientCertificate.value, Data(identity.certificate), "the TV is shown the imported certificate")

        // Afterwards only that certificate: the session runs over it.
        let state = Locked(VidaaTvState())
        let session = try await VidaaSession.open(link: try await tls.open(host: "127.0.0.1", pin: pin, port: Int(tv.port)), login: login,
                                                  onMessage: { topic, payload in state.mutate { $0 = $0.apply(topic: topic, payload: payload) } }, onClosed: {})
        try await waitUntil { state.value.muted == true }
        try session.publish(session.topics.sendKey, "KEY_MUTE")
        try await waitUntil { tv.received.value.contains("publish \(session.topics.sendKey) KEY_MUTE") }
        session.close()

        do {
            _ = try await tls.open(host: "127.0.0.1", pin: String(repeating: "0", count: 64), port: Int(tv.port))
            XCTFail("another certificate than the pinned one must not connect")
        } catch is PinMismatchError {
        }
    }

    /// Android's TvLanTest: the TV's remote port is only ever opened on the LAN.
    func testAPublicAddressIsRefusedBeforeConnecting() async throws {
        let identity = try madeUpIdentity()
        do {
            _ = try await openVidaaLink(identity: identity, host: "8.8.8.8", pin: nil)
            XCTFail("a public address must be refused")
        } catch {
            XCTAssertTrue(error is NotLanError, "\(error)")
        }
    }
}
