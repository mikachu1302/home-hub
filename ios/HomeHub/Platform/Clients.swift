import Foundation
import HomeHubCore

/// Talks to Shelly Gen2/Gen3 devices with JSON-RPC over `POST /rpc` (docs/PROTOCOLS.md), as Android's `ShellyClient`.
final class ShellyClient {
    private let http: LanHttp
    private let lock = NSLock()
    private var nextId = 1

    init(http: LanHttp = LanHttp()) { self.http = http }

    private func id() -> Int { lock.lock(); defer { lock.unlock() }; nextId += 1; return nextId }

    private func rpc(_ address: String, _ method: String, _ params: [String: Any]? = nil) async throws -> JsonObject {
        try ShellyJson.result(try await http.post(address, "/rpc", ShellyJson.request(id(), method, params)))
    }

    /// `GET /shelly`: nil when the host is not a Gen2+ Shelly.
    func identify(_ address: String) async throws -> ShellyInfo? { ShellyJson.parseIdentity(try await http.get(address, "/shelly")) }

    func switches(_ address: String) async throws -> [SwitchStatus] { ShellyJson.parseSwitches(try await rpc(address, "Shelly.GetStatus")) }

    /// Switches one channel. The answer is the state *before* the change, so callers read the status back.
    func set(_ address: String, _ channel: Int, _ on: Bool) async throws {
        _ = try await rpc(address, "Switch.Set", ShellyJson.setParams(channel, on))
    }

    func config(_ address: String, _ channel: Int) async throws -> SwitchConfig {
        ShellyJson.parseSwitchConfig(try await rpc(address, "Switch.GetConfig", ["id": channel]))
    }

    func setConfig(_ address: String, _ config: SwitchConfig) async throws {
        _ = try await rpc(address, "Switch.SetConfig", ShellyJson.setConfigParams(config))
    }
}

/// A bridge problem the user can act on; the message is shown as it is.
struct BridgeError: Error, LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// The IR Bridge (ESPHome web server) with its digest login, as Android's `IrBridgeClient`: one challenge is reused
/// for every request (counting `nc` up) and fetched again only on a 401. Requests run one at a time, in order.
actor IrBridgeClient {
    private let http: LanHttp
    private var challenge: (host: String, challenge: DigestChallenge)?
    private var count = 0
    private var queue: Task<Void, Never> = Task {}

    init(http: LanHttp = LanHttp()) { self.http = http }

    /// Sends [key]'s IR code.
    func press(_ host: String, _ login: BridgeLogin?, _ key: IrKey) async throws {
        try await serial { try await self.call(host, login, "POST", irPressPath(key), key) }
    }

    /// Checks address, login and that [key] exists, without sending anything.
    func check(_ host: String, _ login: BridgeLogin?, _ key: IrKey) async throws {
        try await serial { try await self.call(host, login, "GET", irButtonPath(key), key) }
    }

    /// Runs [work] after every request queued before it (an actor alone does not keep the order across awaits).
    private func serial(_ work: @escaping () async throws -> Void) async throws {
        let previous = queue
        let mine = Task { () async throws -> Void in
            await previous.value
            try await work()
        }
        queue = Task { _ = try? await mine.value }
        try await mine.value
    }

    private func call(_ host: String, _ login: BridgeLogin?, _ method: String, _ path: String, _ key: IrKey) async throws {
        var fresh = false
        while true {
            var headers = [String: String]()
            if let login, let c = challenge, c.host == host {
                count += 1
                headers["Authorization"] = Digest.authorization(c.challenge, user: login.user, password: login.password, method: method, uri: path,
                                                                count: count, cnonce: Self.cnonce())
            }
            let a = try await http.send(host, path, method: method, body: method == "POST" ? "" : nil, headers: headers)
            switch a.code {
            case 200..<300:
                return
            case 401:
                guard login != nil else { throw BridgeError(message: "The bridge asks for a login. Enter it in Settings.") }
                if fresh { throw BridgeError(message: "User or password is wrong.") }
                guard let next = a.header("WWW-Authenticate").flatMap(Digest.parseChallenge) else {
                    throw BridgeError(message: "The bridge asks for a login type this app does not support.")
                }
                challenge = (host, next)
                count = 0
                fresh = true
            case 404:
                throw BridgeError(message: "The bridge has no key \"\(key.bridgeName)\". Check its firmware.")
            default:
                throw HttpError(message: "The bridge answered HTTP \(a.code)")
            }
        }
    }

    private static func cnonce() -> String { (0..<8).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined() }
}

/// Finds Shelly devices by asking every address of the phone's /24 for `GET /shelly`. Runs only when the user taps
/// "Find devices" (AGENTS.md), and only works at home (a VPN does not carry it).
func findShellys() async -> [SavedDevice] {
    guard let network = LocalNetwork.current() else { return [] }
    let client = ShellyClient(http: LanHttp(timeout: 1.5))
    let hosts = network.neighbours()
    var found = [SavedDevice]()
    for start in stride(from: 0, to: hosts.count, by: 48) {
        await withTaskGroup(of: SavedDevice?.self) { group in
            for address in hosts[start..<min(start + 48, hosts.count)] {
                group.addTask {
                    guard let info = try? await client.identify(address), let channels = try? await client.switches(address).count,
                          channels > 0 else { return nil }
                    return SavedDevice(id: info.id, address: address, app: info.app, gen: info.gen, channels: channels)
                }
            }
            for await d in group { if let d { found.append(d) } }
        }
    }
    return found
}
