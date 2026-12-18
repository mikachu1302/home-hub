import Foundation
import Network
import HomeHubCore

/// Talks to the TV's UPnP RenderingControl (see TvAudio.swift in the core). Plain HTTP + SOAP; the app's
/// Info.plist allows cleartext to local addresses for this.
struct AudioClient {
    let tv: AudioTv

    /// Through the LAN-only client (AGENTS.md): plain HTTP + SOAP to the TV's own address.
    private func call(_ action: String, _ args: String) async throws -> String {
        let http = LanHttp(timeout: 3, port: UInt16(clamping: tv.port))
        let a = try await http.send(tv.host, tv.control, method: "POST", body: Upnp.envelope(action, args), headers: [
            "Content-Type": "text/xml; charset=\"utf-8\"", "SOAPACTION": "\"\(Upnp.rendering)#\(action)\"",
        ])
        guard (200..<300).contains(a.code) else { throw ConnectionError(message: "The TV answered with an error") }
        return a.body
    }

    private let master = "<Channel>Master</Channel>"

    func read() async throws -> TvAudio {
        guard let level = Upnp.parseVolume(try await call("GetVolume", master)) else { throw ConnectionError(message: "no volume in the answer") }
        let muted = Upnp.parseMute(try await call("GetMute", master)) ?? false
        return TvAudio(level: level, muted: muted)
    }

    func setVolume(_ level: Int) async throws {
        _ = try await call("SetVolume", "\(master)<DesiredVolume>\(min(max(level, 0), 100))</DesiredVolume>")
    }

    func setMute(_ on: Bool) async throws {
        _ = try await call("SetMute", "\(master)<DesiredMute>\(on ? 1 : 0)</DesiredMute>")
    }
}

/// Starts `app` through the stick's DIAL service (`POST http://<host>:8008/apps/<app>`), for apps that ignore app links.
func startDialApp(host: String, app: String, port: UInt16 = 8008) async {
    guard let encoded = app.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return }
    _ = try? await LanHttp(timeout: 4, port: port).send(host, "/apps/\(encoded)", method: "POST", body: "",
                                                      headers: ["Content-Type": "text/plain; charset=\"utf-8\""])
}

/// Looks for TVs on the phone's /24 network: with a UPnP renderer, or only the Hisense remote port (those come back
/// without a renderer, `AudioTv.hasRenderer`). It asks each address for the Hisense VIDAA
/// renderer description (an SSDP search would need Apple's multicast entitlement, which free accounts lack).
/// Runs only when the user asks (Settings > TV).
func discoverAudioTvs() async -> [AudioTv] {
    guard let network = LocalNetwork.current() else { return [] }
    let http = LanHttp(timeout: 1.2, port: UInt16(Upnp.vidaaPort))

    func describe(_ host: String) async -> AudioTv? {
        guard let a = try? await http.send(host, Upnp.vidaaDescription, method: "GET", body: nil), a.code == 200,
              let parsed = Upnp.parseDescription(a.body) else { return nil }
        return AudioTv(name: parsed.name, host: host, port: Upnp.vidaaPort, control: parsed.control)
    }

    // A Hisense TV without a renderer (a 2025 model had none) still listens on its remote port: list it too, so that
    // the TV page can pair with it. Only a connect, nothing is sent.
    func find(_ host: String) async -> AudioTv? {
        // Both at once, so the sweep takes no longer than before.
        async let renderer = describe(host)
        async let remote = tcpPortOpen(host, UInt16(VIDAA_PORT), timeout: 1.0)
        if let tv = await renderer { return tv }
        return await remote ? remoteOnlyTv(host: host) : nil
    }

    return await network.sweep(find).sorted { $0.host < $1.host }
}

/// Whether `host` (on the LAN: resolved and checked first, AGENTS.md) accepts a TCP connection on `port`. Sends nothing.
func tcpPortOpen(_ host: String, _ port: UInt16, timeout: TimeInterval) async -> Bool {
    guard let address = try? await LanHttp.resolveLan(host), let nwPort = NWEndpoint.Port(rawValue: port) else { return false }
    let connection = NWConnection(host: NWEndpoint.Host(address), port: nwPort, using: .tcp)
    let queue = DispatchQueue(label: "homehub.portprobe")
    return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
        let once = OnceFlag()
        let finish: (Bool) -> Void = { open in
            guard once.claim() else { return }
            connection.cancel()
            continuation.resume(returning: open)
        }
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready: finish(true)
            case .failed, .waiting, .cancelled: finish(false)
            default: break
            }
        }
        queue.asyncAfter(deadline: .now() + timeout) { finish(false) }
        connection.start(queue: queue)
    }
}
