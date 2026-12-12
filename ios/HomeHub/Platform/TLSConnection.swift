import Foundation
import Network
import Security
import HomeHubCore

struct PinMismatchError: Error, LocalizedError {
    var errorDescription: String? { "The TV's certificate changed: pair again" }
}

struct ConnectionError: Error, LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// The stick refused our certificate in the handshake (the alerts "bad", "unsupported", "revoked", "expired" and "unknown
/// certificate", and "access denied"). With TLS 1.3 the stick instead finishes the handshake and closes without a word,
/// which the connection's first-message check sees (`RemoteConnection`); this covers the TLS 1.2 way.
func isRejectedCertificate(_ error: Error) -> Bool {
    guard case .tls(let status)? = error as? NWError else { return false }
    // errSSLPeerBadCert, ...UnsupportedCert, ...CertRevoked, ...CertExpired, ...CertUnknown, ...AccessDenied
    return [-9824, -9825, -9826, -9827, -9828, -9832].contains(Int(status))
}

/// A connection as a stream of bytes: TLS in the app (`TLSConnection`), plain loopback TCP in the tests.
protocol ByteLink: AnyObject {
    /// Queues `bytes` for sending; they go out in the order of the calls.
    func send(_ bytes: [UInt8])
    /// Sends `bytes` as the last thing, then closes.
    func sendThenClose(_ bytes: [UInt8])
    /// Waits for the next piece of data; throws when the other side closes the connection.
    func receive() async throws -> [UInt8]
    func close()
}

/// A TLS connection with our client certificate. The TV's certificate is self-signed, so there is no CA to
/// check; instead, once paired, we pin its fingerprint: `pin` nil accepts any certificate (pairing, which
/// records it), otherwise only that exact certificate is accepted.
final class TLSConnection: ByteLink {
    private let connection: NWConnection
    private let queue: DispatchQueue
    private let check: PinCheck

    /// DER of the TV's certificate, once the handshake got that far.
    var serverCertificate: Data? { check.certificate }

    /// `identity` nil: the phone's own certificate for the Android TV stick; the Hisense TV gets the imported one.
    init(host: String, port: UInt16, pin: String?, identity: SecIdentity? = nil) throws {
        let identity = try identity ?? Identity.identity()
        let queue = DispatchQueue(label: "tvremote.tls")
        let check = PinCheck(pin: pin)
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        if let secIdentity = sec_identity_create(identity) {
            sec_protocol_options_set_local_identity(options, secIdentity)
        }
        sec_protocol_options_set_verify_block(options, { _, trust, complete in
            let secTrust = sec_trust_copy_ref(trust).takeRetainedValue()
            guard let chain = SecTrustCopyCertificateChain(secTrust) as? [SecCertificate], let leaf = chain.first else {
                complete(false)
                return
            }
            complete(check.evaluate(SecCertificateCopyData(leaf) as Data))
        }, queue)

        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 10
        let parameters = NWParameters(tls: tls, tcp: tcp)
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { throw ConnectionError(message: "bad port") }
        self.queue = queue
        self.check = check
        connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: parameters)
    }

    /// Opens the connection and completes the TLS handshake.
    func connect(timeout: TimeInterval = 5) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let once = OnceFlag()
            let finish: (Result<Void, Error>) -> Void = { result in
                guard once.claim() else { return }
                continuation.resume(with: result)
            }
            connection.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    finish(.success(()))
                case .failed(let error), .waiting(let error):
                    self.connection.cancel()
                    finish(.failure(self.wasPinMismatch ? PinMismatchError() : error))
                case .cancelled:
                    finish(.failure(self.wasPinMismatch ? PinMismatchError() : ConnectionError(message: "connection closed")))
                default:
                    break
                }
            }
            queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                // Only a connection that is not ready yet is given up: one that connected stays open.
                guard let self, once.claim() else { return }
                self.connection.cancel()
                continuation.resume(throwing: ConnectionError(message: "The TV did not answer"))
            }
            connection.start(queue: queue)
        }
    }

    private var wasPinMismatch: Bool { check.mismatch }

    /// Queues `bytes` for sending; they go out in the order of the calls. A failure closes the connection.
    func send(_ bytes: [UInt8]) {
        connection.send(content: Data(bytes), completion: .contentProcessed { [weak self] error in
            if error != nil { self?.connection.cancel() }
        })
    }

    func sendThenClose(_ bytes: [UInt8]) {
        connection.send(content: Data(bytes), completion: .contentProcessed { [weak self] _ in self?.connection.cancel() })
    }

    /// Waits for the next piece of data; throws when the TV closes the connection.
    func receive() async throws -> [UInt8] {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[UInt8], Error>) in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, isComplete, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let data, !data.isEmpty {
                    continuation.resume(returning: [UInt8](data))
                } else if isComplete {
                    continuation.resume(throwing: ConnectionError(message: "The TV closed the connection"))
                } else {
                    continuation.resume(returning: [])
                }
            }
        }
    }

    func close() { connection.cancel() }
}

/// Remembers the TV's certificate and whether it matched the pin (the handshake runs on another queue).
private final class PinCheck {
    private let lock = NSLock()
    private let pin: String?
    private var seen: Data?
    private var wrong = false

    init(pin: String?) { self.pin = pin }

    var certificate: Data? { lock.lock(); defer { lock.unlock() }; return seen }
    var mismatch: Bool { lock.lock(); defer { lock.unlock() }; return wrong }

    func evaluate(_ der: Data) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        seen = der
        let ok = pin == nil || SHA256.hex([UInt8](der)) == pin
        if !ok { wrong = true }
        return ok
    }
}
