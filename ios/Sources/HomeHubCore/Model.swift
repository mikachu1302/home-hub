import Foundation

/// The app's sections (Android's `Section`; SwiftUI has a `Section` of its own). The menu is the start screen; the
/// others open full screen. Raw values are stored, so they match the Android names and never change.
public enum AppSection: String, CaseIterable {
    case menu = "MENU", switches = "SWITCHES", amp = "AMP", tv = "TV", tvIr = "TV_IR", hdmi = "HDMI", settings = "SETTINGS", page = "PAGE"
}

/// The sections the menu lists, in the default order, with their default titles.
public let menuSectionList: [AppSection] = [.switches, .amp, .tv, .tvIr, .hdmi]

public func defaultTitle(_ section: AppSection) -> String {
    switch section {
    case .switches: return "Switches"
    case .amp: return "Amplifier"
    case .tv: return "Android TV"
    case .tvIr: return "TV"
    case .hdmi: return "HDMI Switch"
    case .settings: return "Settings"
    case .menu: return "Home Hub"
    case .page: return "Page"
    }
}

/// The menu sections in the user's order (ids are `Section` raw values; unknown ids are ignored, new sections come last).
public func menuSections(_ order: [String]) -> [AppSection] { sortByOrder(menuSectionList, { $0.rawValue }, order) }

/// The user's title for [section], or the default when none is set.
public func sectionTitle(_ section: AppSection, _ names: [String: String]) -> String {
    let t = trimmed(names[section.rawValue] ?? "")
    return t.isEmpty ? defaultTitle(section) : t
}

/// How the Switches page lists the outputs.
public enum SwitchView: String, CaseIterable { case rooms = "ROOMS", all = "ALL" }

/// How big the Switches page draws an output: a full-width row, or a compact card two to a row.
public enum SwitchLayout: String, CaseIterable { case list = "LIST", grid = "GRID" }

/// The two looks, taken over from tv-remote (docs/DESIGN.md). Raw values are stored and shared (`prefs.style`).
public enum UiStyle: String, CaseIterable {
    case crt = "Crt", glass = "Glass"
    public var label: String { self == .crt ? "Neon CRT" : "Glass" }
    public var blurb: String { self == .crt ? "Square, glowing, scanlines" : "Round, soft, dial" }
}

/// The corners of keys, panes and chips. `auto` follows the style (square for Neon CRT, round for Glass). Raw values
/// are stored and shared (`prefs.corners`).
public enum Corners: String, CaseIterable {
    case auto, round, square
    public var label: String {
        switch self {
        case .auto: return "Auto"
        case .round: return "Round"
        case .square: return "Square"
        }
    }
    /// Unknown or missing → `auto`.
    public static func byId(_ id: String?) -> Corners { id.flatMap(Corners.init(rawValue:)) ?? .auto }
}

/// The screen behind the pages: the style's own soft colour glows, the palette's flat colour, or black (OLED). Raw values
/// are stored and shared (`prefs.backdrop`).
public enum Backdrop: String, CaseIterable {
    case glow, plain, black
    public var label: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    /// Unknown or missing → `glow`.
    public static func byId(_ id: String?) -> Backdrop { id.flatMap(Backdrop.init(rawValue:)) ?? .glow }
}

/// How tall the keys are: `scale` times the usual height (`prefs.keySize`).
public enum KeySize: String, CaseIterable {
    case small, normal, large
    public var label: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    public var scale: Double {
        switch self {
        case .small: return 0.88
        case .normal: return 1
        case .large: return 1.14
        }
    }
    /// Unknown or missing → `normal`.
    public static func byId(_ id: String?) -> KeySize { id.flatMap(KeySize.init(rawValue:)) ?? .normal }
}

/// The size of all text in the app: `scale` times the usual size (`prefs.textSize`).
public enum TextSize: String, CaseIterable {
    case small, normal, large
    public var label: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    public var scale: Double {
        switch self {
        case .small: return 0.9
        case .normal: return 1
        case .large: return 1.15
        }
    }
    /// Unknown or missing → `normal`.
    public static func byId(_ id: String?) -> TextSize { id.flatMap(TextSize.init(rawValue:)) ?? .normal }
}

/// Look and colours, a preference. [palette] is a palette id; an unknown one shows the default.
public struct Appearance: Equatable {
    public var style: UiStyle = .crt
    public var palette = "neon"
    /// Scanlines over the CRT style.
    public var scanlines = true
    public var corners: Corners = .auto
    public var backdrop: Backdrop = .glow
    public var keySize: KeySize = .normal
    public var textSize: TextSize = .normal
    public init(style: UiStyle = .crt, palette: String = "neon", scanlines: Bool = true, corners: Corners = .auto,
                backdrop: Backdrop = .glow, keySize: KeySize = .normal, textSize: TextSize = .normal) {
        self.style = style; self.palette = palette; self.scanlines = scanlines; self.corners = corners
        self.backdrop = backdrop; self.keySize = keySize; self.textSize = textSize
    }
}

/// The user's settings for one output (channel). Blank means "not set"; [icon] is an `OutputIcon` id.
public struct OutputPrefs: Equatable {
    public var name = ""
    public var room = ""
    public var icon = ""
    public init(name: String = "", room: String = "", icon: String = "") { self.name = name; self.room = room; self.icon = icon }
}

/// The icons an output can have. The raw value is stored and shared; unknown ids fall back to `.generic`.
public enum OutputIcon: String, CaseIterable {
    case generic, ceiling, lamp, strip, socket, fan, heater, media

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .generic: return "Switch"
        case .ceiling: return "Ceiling light"
        case .lamp: return "Lamp"
        case .strip: return "LED strip"
        case .socket: return "Socket"
        case .fan: return "Fan"
        case .heater: return "Heater"
        case .media: return "TV / media"
        }
    }

    public static func fromId(_ id: String) -> OutputIcon { OutputIcon(rawValue: id) ?? .generic }
}

func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

/// A Shelly the user has found. [address] is kept so the device also works through the VPN, where mDNS names do not
/// resolve. [outputs] holds the user's settings per channel.
public struct SavedDevice: Equatable {
    public var id: String
    public var address: String
    public var app: String
    public var gen: Int
    public var channels: Int
    public var outputs: [Int: OutputPrefs]

    public init(id: String, address: String, app: String, gen: Int, channels: Int, outputs: [Int: OutputPrefs] = [:]) {
        self.id = id; self.address = address; self.app = app; self.gen = gen; self.channels = channels; self.outputs = outputs
    }

    public func prefsOf(_ channel: Int) -> OutputPrefs { outputs[channel] ?? OutputPrefs() }

    public func nameOf(_ channel: Int) -> String {
        let n = trimmed(prefsOf(channel).name)
        if !n.isEmpty { return n }
        return channels > 1 ? "\(app) · \(channel + 1)" : app
    }

    public func roomOf(_ channel: Int) -> String { trimmed(prefsOf(channel).room) }

    public func iconOf(_ channel: Int) -> OutputIcon { OutputIcon.fromId(prefsOf(channel).icon) }

    public func withPrefs(_ channel: Int, _ prefs: OutputPrefs) -> SavedDevice {
        var d = self
        d.outputs[channel] = prefs
        return d
    }
}

/// Timer presets offered in the editor, in seconds.
public let delayPresets: [Double] = [60, 300, 420, 900, 1800, 3600, 7200]

/// "45 s", "7 min", "1 min 30 s", "2 h", "1 h 30 min" (spec/fixtures/delay-format.json).
public func formatDelay(_ seconds: Double) -> String {
    let total = seconds.isFinite ? Int64(min(max(seconds.rounded(), 0), 1e15)) : 0
    if total == 0 { return "0 s" }
    let h = total / 3600, m = total % 3600 / 60, s = total % 60
    return [h > 0 ? "\(h) h" : nil, m > 0 ? "\(m) min" : nil, s > 0 ? "\(s) s" : nil].compactMap { $0 }.joined(separator: " ")
}

/// "7.6 W"; whole numbers below 10000 without decimals ("0 W"). Rounded through whole tenths, half a tenth up, so every
/// platform shows the same digits (spec/fixtures/watts-format.json).
public func formatWatts(_ watts: Double) -> String {
    if watts == watts.rounded(.down) && abs(watts) < 10_000 { return "\(Int64(watts)) W" }
    let tenths = watts.isFinite ? Int64(min(max((watts * 10).rounded(), -1e15), 1e15)) : 0
    return (tenths < 0 ? "-" : "") + "\(abs(tenths) / 10).\(abs(tenths) % 10) W"
}

func byAppThenId(_ a: SavedDevice, _ b: SavedDevice) -> Bool { a.app != b.app ? a.app < b.app : a.id < b.id }

/// Merges newly found devices into the saved list: keeps the user's settings, updates address and channel count.
public func mergeDevices(_ saved: [SavedDevice], _ found: [SavedDevice]) -> [SavedDevice] {
    var byId = [String: SavedDevice]()
    for d in saved { byId[d.id] = d }
    for f in found {
        if var old = byId[f.id] {
            old.address = f.address; old.app = f.app; old.gen = f.gen; old.channels = f.channels
            byId[f.id] = old
        } else {
            byId[f.id] = f
        }
    }
    return byId.values.sorted(by: byAppThenId)
}

/// Every room name in use, without duplicates (case-insensitive, first spelling wins), sorted.
public func roomsInUse(_ devices: [SavedDevice]) -> [String] {
    var seen = Set<String>()
    var out = [String]()
    for d in devices {
        for ch in 0..<d.channels {
            let r = d.roomOf(ch)
            if !r.isEmpty && seen.insert(r.lowercased()).inserted { out.append(r) }
        }
    }
    return out.sorted { $0.lowercased() < $1.lowercased() }
}

/// A room heading with its items; [room] is nil for the "Other" group (no room set).
public struct RoomGroup<T> {
    public var room: String?
    public var items: [T]
    public init(room: String?, items: [T]) { self.room = room; self.items = items }
}

/// Groups [items] by room (spec/fixtures/room-grouping.json): rooms follow [roomOrder] (case-insensitive), then the
/// rest alphabetically; the first spelling wins; items keep their order; items without a room come last.
public func groupByRoom<T>(_ items: [T], _ roomOf: (T) -> String, _ roomOrder: [String] = []) -> [RoomGroup<T>] {
    var rank = [String: Int]()
    for (i, r) in roomOrder.enumerated() where rank[trimmed(r).lowercased()] == nil { rank[trimmed(r).lowercased()] = i }
    var keys = [String]()
    var groups = [String: RoomGroup<T>]()
    var rest = [T]()
    for item in items {
        let r = trimmed(roomOf(item))
        if r.isEmpty { rest.append(item); continue }
        let k = r.lowercased()
        if groups[k] == nil { keys.append(k); groups[k] = RoomGroup(room: r, items: []) }
        groups[k]!.items.append(item)
    }
    let sorted = keys.sorted { a, b in
        let ra = rank[a] ?? Int.max, rb = rank[b] ?? Int.max
        return ra != rb ? ra < rb : a < b
    }.map { groups[$0]! }
    return rest.isEmpty ? sorted : sorted + [RoomGroup(room: nil, items: rest)]
}

/// The key an output is ordered and shared by.
public func outputKey(_ deviceId: String, _ channel: Int) -> String { "\(deviceId)/\(channel)" }

/// [items] in the saved [order] (by key); items not in it keep their relative order and come last.
public func sortByOrder<T>(_ items: [T], _ keyOf: (T) -> String, _ order: [String]) -> [T] {
    var rank = [String: Int]()
    for (i, k) in order.enumerated() where rank[k] == nil { rank[k] = i }
    return items.enumerated().sorted { a, b in
        let ra = rank[keyOf(a.element)] ?? Int.max, rb = rank[keyOf(b.element)] ?? Int.max
        return ra != rb ? ra < rb : a.offset < b.offset
    }.map(\.element)
}

/// [list] with the element at [from] moved by [delta] places (clamped to the ends).
public func moved<T>(_ list: [T], _ from: Int, _ delta: Int) -> [T] {
    guard list.indices.contains(from) else { return list }
    let to = min(max(from + delta, 0), list.count - 1)
    if to == from { return list }
    var l = list
    l.insert(l.remove(at: from), at: to)
    return l
}

public enum DeviceJson {
    public static func toJson(_ devices: [SavedDevice]) -> [Any] {
        devices.map { d in
            var outputs = [String: Any]()
            for (ch, p) in d.outputs { outputs[String(ch)] = ["name": p.name, "room": p.room, "icon": p.icon] }
            return ["id": d.id, "address": d.address, "app": d.app, "gen": d.gen, "channels": d.channels, "outputs": outputs] as [String: Any]
        }
    }

    public static func encode(_ devices: [SavedDevice]) -> String { Json.text(toJson(devices)) }

    public static func fromJson(_ array: [Any]?) -> [SavedDevice] {
        (array ?? []).compactMap { v -> SavedDevice? in
            guard let raw = v as? [String: Any] else { return nil }
            let o = JsonObject(raw)
            let id = o.optString("id"), address = o.optString("address")
            guard !id.isEmpty, !address.isEmpty else { return nil }
            return SavedDevice(id: id, address: address, app: o.optString("app"), gen: o.optInt("gen", 2),
                               channels: max(o.optInt("channels", 1), 0), outputs: outputs(o))
        }
    }

    public static func decode(_ text: String?) -> [SavedDevice] {
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let a = Json.parse(text) as? [Any] else { return [] }
        return fromJson(a)
    }

    private static func outputs(_ o: JsonObject) -> [Int: OutputPrefs] {
        var out = [Int: OutputPrefs]()
        if let outs = o.optObject("outputs") {
            for k in outs.keys {
                guard let ch = Int(k), let p = outs.optObject(k) else { continue }
                out[ch] = OutputPrefs(name: p.optString("name"), room: p.optString("room"), icon: p.optString("icon"))
            }
            return out
        }
        // The first Android version stored only names: {"names": {"0": "Lamp"}}.
        guard let names = o.optObject("names") else { return [:] }
        for k in names.keys { if let ch = Int(k) { out[ch] = OutputPrefs(name: names.optString(k)) } }
        return out
    }
}
