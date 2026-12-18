import Foundation

/// Everything two phones of the same household always share (docs/SHARING.md). A new household setting must be added
/// here, to `SetupShare` and to the doc.
public struct Household: Equatable {
    public var devices: [SavedDevice]
    public var outputOrder: [String]
    public var roomOrder: [String]
    /// The IR Bridge's address; blank = not set up.
    public var irBridge: String
    /// The TV for volume and Wake-on-LAN (Settings > TV); nil = not set up (an import then keeps the receiver's).
    public var tv: VolumeTv?

    public init(devices: [SavedDevice], outputOrder: [String], roomOrder: [String], irBridge: String = "", tv: VolumeTv? = nil) {
        self.devices = devices; self.outputOrder = outputOrder; self.roomOrder = roomOrder; self.irBridge = irBridge; self.tv = tv
    }
}

/// The TV whose own volume the volume keys control (UPnP RenderingControl at host:port control) and that Wake-on-LAN
/// wakes (mac). Household: it is the same TV for everyone at home. Stored the way tv-remote stores its `AudioTv`.
public typealias VolumeTv = AudioTv

/// How the remote keys behave (Settings > Remote): a preference.
public struct RemoteBehaviour: Equatable {
    public var haptics = true
    /// Holding volume, channel or a direction acts like holding a key on a physical remote.
    public var smoothPress = true
    public var keepAwake = true
    /// Dims the screen when idle (for watching TV in the dark).
    public var theater = false
    /// The volume keys control the TV itself (when one is set up) rather than the stick.
    public var tvVolume = true
    /// The volume keys of the TV and Android TV pages go to the amplifier through the IR Bridge (a TV that plays through
    /// the amplifier over optical has no volume of its own). Wins over `tvVolume` while the bridge is set up.
    public var ampVolume = false
    public init(haptics: Bool = true, smoothPress: Bool = true, keepAwake: Bool = true, theater: Bool = false, tvVolume: Bool = true,
                ampVolume: Bool = false) {
        self.haptics = haptics; self.smoothPress = smoothPress; self.keepAwake = keepAwake; self.theater = theater; self.tvVolume = tvVolume
        self.ampVolume = ampVolume
    }

    /// What the volume keys control: one choice, stored as the two settings above.
    public var volumeTarget: VolumeTarget { ampVolume ? .amplifier : tvVolume ? .tv : .stick }

    /// Choosing the amplifier keeps what was chosen before, so that switching it off again goes back there.
    public func with(_ target: VolumeTarget) -> RemoteBehaviour {
        var next = self
        switch target {
        case .amplifier: next.ampVolume = true
        case .tv: next.ampVolume = false; next.tvVolume = true
        case .stick: next.ampVolume = false; next.tvVolume = false
        }
        return next
    }
}

/// What the volume keys of the TV and Android TV pages control.
public enum VolumeTarget: String, CaseIterable, Hashable {
    case amplifier, tv, stick
    public var label: String {
        switch self {
        case .amplifier: return "Amplifier"
        case .tv: return "TV"
        case .stick: return "Stick"
        }
    }
}

/// A tile in the Android TV page's app row (`AppShortcut` in the TV code).
public typealias AppLink = AppShortcut

/// How a person likes to use the app (docs/SHARING.md). Shared too, but the receiving phone chooses whether to take
/// them over. A new preference must be added here, to `SetupShare` and to the doc.
public struct Preferences: Equatable {
    public var switchView: SwitchView
    /// Menu entries in the user's order: `Section` raw values and custom pages as `page:<id>`. Empty = default order.
    public var menuOrder: [String]
    /// The user's titles for menu sections, keyed by `Section` raw value. Missing = default title.
    public var menuNames: [String: String]
    public var appearance: Appearance
    /// The user's own pages. Nil: the payload has none (a link from before custom pages): the receiver keeps its own.
    public var pages: [CustomPage]?
    public var switchLayout: SwitchLayout
    /// Settings > Remote; nil: not in the payload, the receiver keeps its own.
    public var remote: RemoteBehaviour?
    /// The Android TV page's app shortcuts, in order; nil: not in the payload, the receiver keeps its own.
    public var apps: [AppLink]?

    public init(switchView: SwitchView, menuOrder: [String] = [], menuNames: [String: String] = [:], appearance: Appearance = Appearance(),
                pages: [CustomPage]? = [], switchLayout: SwitchLayout = .list, remote: RemoteBehaviour? = nil, apps: [AppLink]? = nil) {
        self.switchView = switchView; self.menuOrder = menuOrder; self.menuNames = menuNames; self.appearance = appearance
        self.pages = pages; self.switchLayout = switchLayout; self.remote = remote; self.apps = apps
    }
}

/// Passwords, only in a link when the sender switched on "Include passwords" for it (docs/SHARING.md).
public struct Secrets: Equatable {
    public var irBridge: BridgeLogin?
    public init(irBridge: BridgeLogin? = nil) { self.irBridge = irBridge }
}

/// What a setup link carries. The sender chooses the parts, so any may be absent (but not all).
public struct SharedSetup: Equatable {
    public var household: Household?
    public var preferences: Preferences?
    public var secrets: Secrets?
    public init(household: Household?, preferences: Preferences?, secrets: Secrets? = nil) {
        self.household = household; self.preferences = preferences; self.secrets = secrets
    }
}

public struct ShareError: Error, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
}

/// The setup as a link for a QR code: `homehub://import?d=<data>`, where data is the JSON payload, raw-deflated and
/// base64url-encoded without padding. Format and rules: docs/SHARING.md; cases: spec/fixtures/setup-share.json.
public enum SetupShare {
    /// Bump when the payload changes in a way an older app cannot read; older apps then refuse it clearly.
    public static let version = 1
    public static let linkPrefix = "homehub://import?d="
    private static let maxPayload = 64 * 1024

    public static func toJsonObject(_ s: SharedSetup) -> [String: Any] {
        var o: [String: Any] = ["v": version]
        if let h = s.household {
            o["devices"] = DeviceJson.toJson(h.devices)
            o["outputOrder"] = h.outputOrder
            o["roomOrder"] = h.roomOrder
            if !h.irBridge.trimmingCharacters(in: .whitespaces).isEmpty { o["irBridge"] = h.irBridge }
            if let tv = h.tv {
                var t: [String: Any] = ["name": tv.name, "host": tv.host, "port": tv.port, "control": tv.control]
                if let mac = tv.mac { t["mac"] = mac }
                o["tv"] = t
            }
        }
        if let p = s.preferences {
            var prefs: [String: Any] = [
                "switchView": p.switchView.rawValue, "menuOrder": p.menuOrder, "menuNames": p.menuNames,
                "style": p.appearance.style.rawValue, "palette": p.appearance.palette, "scanlines": p.appearance.scanlines, "corners": p.appearance.corners.rawValue,
                "backdrop": p.appearance.backdrop.rawValue, "keySize": p.appearance.keySize.rawValue, "textSize": p.appearance.textSize.rawValue,
                "pages": PagesJson.toJson(p.pages ?? []), "switchLayout": p.switchLayout.rawValue,
            ]
            if let r = p.remote {
                prefs["remote"] = ["haptics": r.haptics, "smoothPress": r.smoothPress, "keepAwake": r.keepAwake, "theater": r.theater, "tvVolume": r.tvVolume,
                                   "ampVolume": r.ampVolume]
            }
            if let a = p.apps { prefs["apps"] = a.map { ["name": $0.name, "link": $0.link] } }
            o["prefs"] = prefs
        }
        if let x = s.secrets {
            var secrets = [String: Any]()
            if let b = x.irBridge { secrets["irBridge"] = ["user": b.user, "password": b.password] }
            o["secrets"] = secrets
        }
        return o
    }

    public static func toJson(_ s: SharedSetup) -> String { Json.text(toJsonObject(s)) }

    public static func fromJson(_ text: String) throws -> SharedSetup {
        guard let o = JsonObject(text: text) else { throw ShareError("This is not a Home Hub setup.") }
        let v = o.optInt("v", 0)
        if v < 1 { throw ShareError("This is not a Home Hub setup.") }
        if v > version { throw ShareError("This setup comes from a newer Home Hub. Update the app first.") }
        // The household part is present exactly when "devices" is (the sender may leave it out).
        let household = !o.has("devices") ? nil : Household(
            devices: DeviceJson.fromJson(o.optArray("devices")),
            outputOrder: Json.strings(o.optArray("outputOrder")),
            roomOrder: Json.strings(o.optArray("roomOrder")),
            irBridge: trimmed(o.optString("irBridge")),
            tv: o.optObject("tv").flatMap(volumeTv)
        )
        // Unknown or missing values fall back to the default, so a newer sender's extra preferences do no harm.
        let prefs = o.optObject("prefs").map { p -> Preferences in
            let d = Appearance()
            var names = [String: String]()
            if let n = p.optObject("menuNames") { for k in n.keys { names[k] = n.optString(k) } }
            let palette = p.optString("palette")
            return Preferences(
                switchView: SwitchView(rawValue: p.optString("switchView")) ?? .rooms,
                menuOrder: Json.strings(p.optArray("menuOrder")),
                menuNames: names,
                appearance: Appearance(style: UiStyle(rawValue: p.optString("style")) ?? d.style,
                                       palette: trimmed(palette).isEmpty ? d.palette : palette,
                                       scanlines: p.optBool("scanlines", d.scanlines),
                                       corners: Corners.byId(p.optString("corners")),
                                       backdrop: Backdrop.byId(p.optString("backdrop")),
                                       keySize: KeySize.byId(p.optString("keySize")),
                                       textSize: TextSize.byId(p.optString("textSize"))),
                pages: p.has("pages") ? PagesJson.fromJson(p.optArray("pages")) : nil,
                switchLayout: SwitchLayout(rawValue: p.optString("switchLayout")) ?? .list,
                remote: p.optObject("remote").map { r in
                    let d = RemoteBehaviour()
                    return RemoteBehaviour(haptics: r.optBool("haptics", d.haptics), smoothPress: r.optBool("smoothPress", d.smoothPress),
                                           keepAwake: r.optBool("keepAwake", d.keepAwake), theater: r.optBool("theater", d.theater),
                                           tvVolume: r.optBool("tvVolume", d.tvVolume), ampVolume: r.optBool("ampVolume", d.ampVolume))
                },
                apps: p.optArray("apps").map { a in
                    a.compactMap { v -> AppLink? in
                        guard let raw = v as? [String: Any] else { return nil }
                        let x = JsonObject(raw)
                        let name = trimmed(x.optString("name")), link = trimmed(x.optString("link"))
                        return name.isEmpty || link.isEmpty ? nil : AppLink(name: name, link: link)
                    }
                }
            )
        }
        var secrets: Secrets?
        if let x = o.optObject("secrets") {
            let login = x.optObject("irBridge").map { BridgeLogin(user: $0.optString("user"), password: $0.optString("password")) }
            if let login, !login.user.isEmpty { secrets = Secrets(irBridge: login) }
        }
        if household == nil && prefs == nil && secrets == nil { throw ShareError("This setup is empty.") }
        return SharedSetup(household: household, preferences: prefs, secrets: secrets)
    }

    public static func toLink(_ s: SharedSetup) -> String {
        linkPrefix + Base64Url.encode(Deflate.deflate(Array(toJson(s).utf8)))
    }

    /// Accepts the full link (also with spaces or line breaks around it, as pasted from a messenger).
    public static func fromLink(_ link: String) throws -> SharedSetup {
        let t = trimmed(link)
        guard t.hasPrefix(linkPrefix) else { throw ShareError("This is not a Home Hub setup link.") }
        let data = String(t.dropFirst(linkPrefix.count).prefix { $0 != "&" })
        guard let bytes = Base64Url.decode(data) else { throw ShareError("The setup link is damaged.") }
        let raw: [UInt8]
        do {
            raw = try Deflate.inflate(bytes, limit: maxPayload)
        } catch is Deflate.TooLarge {
            throw ShareError("The setup link is too large.")
        } catch {
            throw ShareError("The setup link is damaged.")
        }
        return try fromJson(String(decoding: raw, as: UTF8.self))
    }

    /// Applies a received setup: devices are matched by id and take the shared version; devices only on this phone
    /// stay. The shared orders come first, local-only entries keep theirs after. A shared bridge address replaces the
    /// local one; none shared keeps it. The same for the TV for volume.
    public static func merge(_ local: Household, _ shared: Household) -> Household {
        let sharedIds = Set(shared.devices.map(\.id))
        let devices = (shared.devices + local.devices.filter { !sharedIds.contains($0.id) }).sorted(by: byAppThenId)
        return Household(
            devices: devices,
            outputOrder: shared.outputOrder + local.outputOrder.filter { !shared.outputOrder.contains($0) },
            roomOrder: shared.roomOrder + local.roomOrder.filter { r in !shared.roomOrder.contains { $0.lowercased() == r.lowercased() } },
            irBridge: trimmed(shared.irBridge).isEmpty ? local.irBridge : shared.irBridge,
            tv: shared.tv ?? local.tv
        )
    }

    /// A TV without an address is useless and dropped, and so is one with only half a renderer (a port without a control
    /// path or the other way round). One with neither is a TV known by its remote alone. A blank MAC is none.
    private static func volumeTv(_ t: JsonObject) -> VolumeTv? {
        let host = trimmed(t.optString("host")), port = t.optInt("port", 0), control = trimmed(t.optString("control"))
        let renderer = (1...65535).contains(port) && !control.isEmpty
        let remoteOnly = port == 0 && control.isEmpty
        guard !host.isEmpty, renderer || remoteOnly else { return nil }
        let name = trimmed(t.optString("name")), mac = trimmed(t.optString("mac"))
        return VolumeTv(name: name.isEmpty ? host : name, host: host, port: port, control: control, mac: mac.isEmpty ? nil : mac)
    }
}
