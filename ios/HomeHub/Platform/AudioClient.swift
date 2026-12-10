import Foundation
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

/// Looks for TVs with a UPnP renderer on the phone's /24 network by asking each address for the Hisense VIDAA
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

    let hosts = network.neighbours()
    var found = [AudioTv]()
    // 48 at a time: enough to sweep a /24 in a few seconds without flooding the Wi-Fi.
    for start in stride(from: 0, to: hosts.count, by: 48) {
        let batch = hosts[start..<min(start + 48, hosts.count)]
        await withTaskGroup(of: AudioTv?.self) { group in
            for host in batch { group.addTask { await describe(host) } }
            for await tv in group { if let tv { found.append(tv) } }
        }
    }
    return found.sorted { $0.host < $1.host }
}
