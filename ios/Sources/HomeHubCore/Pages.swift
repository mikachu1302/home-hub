import Foundation

/// The ready-made blocks a custom page is built from (docs/DESIGN.md, "Custom pages"). The raw value is stored and
/// shared, so it never changes; a block an older app does not know is dropped on reading.
public enum BlockKind: String, CaseIterable {
    case ampVolume = "amp_volume"
    case ampKeys = "amp_keys"
    case tvIrPad = "tv_ir_pad"
    case tvIrKeys = "tv_ir_keys"
    case tvIrVolume = "tv_ir_volume"
    case hdmi = "hdmi"
    case switchOutput = "switch"
    case atvApps = "atv_apps"
    case atvPad = "atv_pad"
    case atvKeys = "atv_keys"
    case atvVolume = "atv_volume"
    case atvNumbers = "atv_numbers"
    case atvMore = "atv_more"
    /// One key that runs the user's own steps (`Block.action`; Actions.swift). As many per section as wanted.
    case action = "action"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .ampVolume: return "Amplifier · volume and mute"
        case .ampKeys: return "Amplifier · power and input"
        case .tvIrPad: return "TV · arrows, OK, back"
        case .tvIrKeys: return "TV · power, source, mute"
        case .tvIrVolume: return "TV · volume"
        case .hdmi: return "HDMI Switch · inputs 1–5, next"
        case .switchOutput: return "Switch · one output"
        case .atvApps: return "Android TV · app shortcuts"
        case .atvPad: return "Android TV · arrows and OK"
        case .atvKeys: return "Android TV · power, home, back, menu, play"
        case .atvVolume: return "Android TV · volume and mute"
        case .atvNumbers: return "Android TV · number pad"
        case .atvMore: return "Android TV · playback and more keys"
        case .action: return "Action · one key, your own steps"
        }
    }

    public var needsOutput: Bool { self == .switchOutput }

    /// A block that talks to the Android TV stick (tv-remote's protocol), not to the IR Bridge.
    public var androidTv: Bool { rawValue.hasPrefix("atv_") }

    public static func byId(_ id: String) -> BlockKind? { BlockKind(rawValue: id) }
}

/// One block on a page; [output] is the output key of a `.switchOutput` block, [action] the steps of an `.action` block.
public struct Block: Equatable, Hashable {
    public var kind: BlockKind
    public var output: String
    public var action: Action?
    public init(_ kind: BlockKind, output: String = "", action: Action? = nil) { self.kind = kind; self.output = output; self.action = action }
}

/// One swipeable part of a page: blocks from top to bottom.
public struct PageSection: Equatable, Hashable {
    public var blocks: [Block]
    public init(_ blocks: [Block] = []) { self.blocks = blocks }
}

/// A page the user built: a title and one or more sections. With more than one, the page swipes sideways between
/// them (tv-remote's pager). [id] is made once and never changes.
public struct CustomPage: Equatable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var sections: [PageSection]
    public init(id: String, title: String, sections: [PageSection] = [PageSection()]) { self.id = id; self.title = title; self.sections = sections }

    /// Every block on the page, section after section.
    public var blocks: [Block] { sections.flatMap(\.blocks) }
}

/// Menu ids: a built-in section is its `Section` raw value, a custom page `page:<id>`.
public let pagePrefix = "page:"

public func pageMenuId(_ page: CustomPage) -> String { pagePrefix + page.id }

/// All menu ids (built-in sections, then the custom pages) in the user's order; unknown ids are ignored, new ones last.
public func menuIds(_ order: [String], _ pages: [CustomPage]) -> [String] {
    sortByOrder(menuSectionList.map(\.rawValue) + pages.map(pageMenuId), { $0 }, order)
}

/// An id for a new page that none of [pages] uses.
public func newPageId(_ pages: [CustomPage], _ random: () -> UInt64) -> String { freshId(Set(pages.map(\.id)), random) }

/// An id for a new action that no action on any of [pages] uses.
public func newActionId(_ pages: [CustomPage], _ random: () -> UInt64) -> String {
    freshId(Set(pages.flatMap { $0.blocks.compactMap { $0.action?.id } }), random)
}

private func freshId(_ used: Set<String>, _ random: () -> UInt64) -> String {
    while true {
        let id = String(random() & 0xFFFF_FFFF, radix: 36)
        if !used.contains(id) { return id }
    }
}

public enum PagesJson {
    public static func toJson(_ pages: [CustomPage]) -> [Any] {
        pages.map { p in
            ["id": p.id, "title": p.title, "sections": p.sections.map { s in ["blocks": s.blocks.map(blockJson)] }] as [String: Any]
        }
    }

    private static func blockJson(_ b: Block) -> [String: Any] {
        var o: [String: Any] = ["kind": b.kind.id]
        if b.kind.needsOutput { o["output"] = b.output }
        if b.kind == .action, let a = b.action {
            o["id"] = a.id
            o["name"] = a.name
            o["steps"] = a.steps.map(stepJson)
        }
        return o
    }

    private static func stepJson(_ s: Step) -> [String: Any] {
        var o: [String: Any] = ["do": s.kind.id]
        switch s.kind {
        case .ir: o["key"] = s.key
        case .switchOn, .switchOff: o["output"] = s.output
        case .wait: o["seconds"] = s.seconds
        default: break
        }
        return o
    }

    private static func blocks(_ a: [Any]?) -> [Block] {
        (a ?? []).compactMap { v -> Block? in
            guard let raw = v as? [String: Any] else { return nil }
            let o = JsonObject(raw)
            guard let kind = BlockKind.byId(o.optString("kind")) else { return nil }
            if kind == .action { return action(o).map { Block(kind, action: $0) } }
            return Block(kind, output: kind.needsOutput ? o.optString("output") : "")
        }
    }

    private static func trim(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// An action without an id is dropped; a missing name becomes "Action"; unknown or incomplete steps are dropped.
    private static func action(_ o: JsonObject) -> Action? {
        let id = trim(o.optString("id"))
        guard !id.isEmpty else { return nil }
        let steps = (o.optArray("steps") ?? []).compactMap { ($0 as? [String: Any]).flatMap { step(JsonObject($0)) } }
        let name = trim(o.optString("name"))
        return Action(id: id, name: name.isEmpty ? "Action" : name, steps: steps)
    }

    private static func step(_ o: JsonObject) -> Step? {
        guard let kind = StepKind(rawValue: o.optString("do")) else { return nil }
        switch kind {
        case .ir:
            let key = trim(o.optString("key"))
            return key.isEmpty ? nil : Step(kind, key: key)
        case .switchOn, .switchOff:
            let out = trim(o.optString("output"))
            return out.isEmpty ? nil : Step(kind, output: out)
        case .wait:
            return Step(kind, seconds: min(max(o.optInt("seconds", waitSeconds.lowerBound), waitSeconds.lowerBound), waitSeconds.upperBound))
        default:
            return Step(kind)
        }
    }

    /// Pages without an id are dropped, a missing title becomes "Page", unknown blocks are dropped. A page from before
    /// sections (a plain "blocks" list) becomes one section; a page always has at least one.
    public static func fromJson(_ a: [Any]?) -> [CustomPage] {
        var seen = Set<String>()
        return (a ?? []).compactMap { v -> CustomPage? in
            guard let raw = v as? [String: Any] else { return nil }
            let o = JsonObject(raw)
            let id = trim(o.optString("id"))
            guard !id.isEmpty, seen.insert(id).inserted else { return nil }
            var sections: [PageSection]
            if let s = o.optArray("sections") {
                sections = s.compactMap { ($0 as? [String: Any]).map { PageSection(blocks(JsonObject($0).optArray("blocks"))) } }
            } else {
                sections = [PageSection(blocks(o.optArray("blocks")))]
            }
            if sections.isEmpty { sections = [PageSection()] }
            let title = trim(o.optString("title"))
            return CustomPage(id: id, title: title.isEmpty ? "Page" : title, sections: sections)
        }
    }

    public static func encode(_ pages: [CustomPage]) -> String { Json.text(toJson(pages)) }

    public static func decode(_ text: String?) -> [CustomPage] { fromJson(Json.parse(text ?? "[]") as? [Any]) }
}
