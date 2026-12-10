import Foundation

/// A Gen2+ Shelly as it answers `GET /shelly`.
public struct ShellyInfo: Equatable {
    public let id: String
    public let model: String
    public let gen: Int
    public let app: String
    public let auth: Bool
    public init(id: String, model: String, gen: Int, app: String, auth: Bool) {
        self.id = id; self.model = model; self.gen = gen; self.app = app; self.auth = auth
    }
}

/// One relay channel's live state (`switch:N` in `Shelly.GetStatus`). Power and voltage are optional.
public struct SwitchStatus: Equatable {
    public let channel: Int
    public let on: Bool
    public let watts: Double?
    public let voltage: Double?
    public init(channel: Int, on: Bool, watts: Double?, voltage: Double?) {
        self.channel = channel; self.on = on; self.watts = watts; self.voltage = voltage
    }
}

/// One relay channel's timers (`Switch.GetConfig`), delays in seconds. They run on the device itself.
public struct SwitchConfig: Equatable {
    public var channel: Int
    public var autoOff: Bool
    public var autoOffDelay: Double
    public var autoOn: Bool
    public var autoOnDelay: Double
    public init(channel: Int, autoOff: Bool, autoOffDelay: Double, autoOn: Bool, autoOnDelay: Double) {
        self.channel = channel; self.autoOff = autoOff; self.autoOffDelay = autoOffDelay; self.autoOn = autoOn; self.autoOnDelay = autoOnDelay
    }
}

/// The device answered, but with an error or something we cannot read.
public struct ShellyError: Error, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
}

/// Parsing and request building for the Shelly Gen2/Gen3 JSON-RPC API (docs/PROTOCOLS.md). Pure: no I/O. The cases
/// in spec/fixtures/shelly-*.json are the contract.
public enum ShellyJson {
    /// `GET /shelly` → identity, or nil when the answer is not from a Gen2+ Shelly.
    public static func parseIdentity(_ text: String) -> ShellyInfo? {
        guard let o = JsonObject(text: text) else { return nil }
        let id = o.optString("id")
        let gen = o.optInt("gen", 0)
        guard !id.isEmpty, gen >= 2 else { return nil }
        return ShellyInfo(id: id, model: o.optString("model"), gen: gen, app: o.optString("app"), auth: o.optBool("auth_en", false))
    }

    /// A JSON-RPC request body for `POST /rpc`.
    public static func request(_ id: Int, _ method: String, _ params: [String: Any]? = nil) -> String {
        var o: [String: Any] = ["id": id, "method": method]
        if let params { o["params"] = params }
        return Json.text(o)
    }

    /// The `result` of a JSON-RPC answer; throws `ShellyError` with the device's message on an error.
    public static func result(_ text: String) throws -> JsonObject {
        guard let o = JsonObject(text: text) else { throw ShellyError("Unexpected answer") }
        if let r = o.optObject("result") { return r }
        if let e = o.optObject("error") {
            let m = e.optString("message")
            throw ShellyError(m.isEmpty ? "Error \(e.optInt("code"))" : m)
        }
        throw ShellyError("Unexpected answer")
    }

    /// `Shelly.GetStatus` result → every `switch:N`, sorted by channel.
    public static func parseSwitches(_ result: JsonObject) -> [SwitchStatus] {
        result.keys.filter { $0.hasPrefix("switch:") }.compactMap { key -> SwitchStatus? in
            guard let s = result.optObject(key), let channel = Int(key.dropFirst("switch:".count)), s.has("output") else { return nil }
            return SwitchStatus(channel: channel, on: s.optBool("output"),
                                watts: s.isNull("apower") ? nil : s.optDouble("apower"),
                                voltage: s.isNull("voltage") ? nil : s.optDouble("voltage"))
        }.sorted { $0.channel < $1.channel }
    }

    /// `Switch.GetConfig` result → timers.
    public static func parseSwitchConfig(_ r: JsonObject) -> SwitchConfig {
        SwitchConfig(channel: r.optInt("id"), autoOff: r.optBool("auto_off"), autoOffDelay: r.optDouble("auto_off_delay", 60),
                     autoOn: r.optBool("auto_on"), autoOnDelay: r.optDouble("auto_on_delay", 60))
    }

    /// Params for `Switch.SetConfig`: only the timer fields, everything else on the device stays as it is.
    public static func setConfigParams(_ c: SwitchConfig) -> [String: Any] {
        ["id": c.channel, "config": ["auto_off": c.autoOff, "auto_off_delay": c.autoOffDelay, "auto_on": c.autoOn, "auto_on_delay": c.autoOnDelay]]
    }

    public static func setParams(_ channel: Int, _ on: Bool) -> [String: Any] { ["id": channel, "on": on] }
}
