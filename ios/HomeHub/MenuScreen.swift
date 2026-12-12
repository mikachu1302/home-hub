import SwiftUI
import HomeHubCore

/// Polls the switches every 5 s while the view is shown and `enabled` (Android's `PollDevices`); `withConfig` reads the
/// timers once.
struct PollDevices: ViewModifier {
    @EnvironmentObject private var vm: HomeModel
    var enabled = true
    let withConfig: Bool

    func body(content: Content) -> some View {
        content.task(id: enabled) {
            guard enabled else { return }
            var first = true
            while !Task.isCancelled {
                await vm.refresh(withConfig: withConfig && first)
                first = false
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }
}

/// The start screen: one entry per built-in section and per custom page, in the user's order. "Edit" switches to a
/// list where entries are dragged into order, renamed or (custom pages) deleted, and new pages are added.
struct MenuScreen: View {
    @EnvironmentObject private var vm: HomeModel
    @EnvironmentObject private var tvVm: RemoteViewModel
    @EnvironmentObject private var hisense: TvViewModel
    @Environment(\.term) private var term
    @State private var editing = Demo.enabled && Demo.editing
    @State private var renaming: String?
    @State private var deleting: String?

    var body: some View {
        ZStack {
            ScrollView {
                VStack(spacing: Dimens.gap) {
                    PageHeader("Home Hub") {
                        HStack(spacing: 8) {
                            HeaderTextKey(description: editing ? "Done editing the menu" : "Edit the menu", text: editing ? "Done" : "Edit") { editing.toggle() }
                            HeaderKey(description: "Settings", crtText: "SET", glyph: "gear", onClick: { vm.open(.settings) })
                        }
                    }
                    if editing { editList } else { entries }
                }
                .padding(.init(top: Dimens.topPadding, leading: Dimens.screenPadding, bottom: 32, trailing: Dimens.screenPadding))
            }
            if let id = deleting, let page = vm.pages.first(where: { pageMenuId($0) == id }) {
                DeletePageDialog(title: page.title, onDelete: { deleting = nil; vm.deletePage(page.id) }, onCancel: { deleting = nil })
            }
            if let id = renaming {
                let page = vm.pages.first { pageMenuId($0) == id }
                let section = AppSection(rawValue: id)
                RenameDialog(current: vm.menuTitle(id), defaultName: section.map(defaultTitle) ?? page?.title ?? "", onSave: { name in
                    if var p = page {
                        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !t.isEmpty { p.title = t; vm.updatePage(p) }
                    } else if let section {
                        vm.renameSection(section, name)
                    }
                    renaming = nil
                }, onDismiss: { renaming = nil })
            }
        }
        .modifier(PollDevices(withConfig: false))
        .backHandler(enabled: editing) { editing = false }
    }

    @ViewBuilder private var editList: some View {
        ReorderableList(items: vm.menu, keyOf: { $0 }, nameOf: vm.menuTitle, onMove: vm.moveMenu) { id in
            Text(vm.menuTitle(id)).font(term.font(16)).foregroundColor(term.text).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            TButton(kind: .text, action: { renaming = id }) { Text("Rename") }
            // Only custom pages can go; the built-in pages stay (docs/DESIGN.md).
            if vm.pages.contains(where: { pageMenuId($0) == id }) {
                TButton(kind: .text, action: { deleting = id }) { Text("Delete").foregroundColor(term.warn) }
            }
        }
        TText("Drag the handle to move. A name is also the page's title. Your own pages can be deleted.", size: 12, color: term.dim)
            .frame(maxWidth: .infinity, alignment: .leading)
        TButton(kind: .outlined, action: {
            let page = vm.newPage()
            editing = false
            vm.openPage(page.id)
        }) { Text("+ New page").frame(maxWidth: .infinity, minHeight: 44) }
        TText("Build your own page from blocks: amplifier, TV, Android TV, HDMI Switch, switches, actions.", size: 12, color: term.dim)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var entries: some View {
        let switches = switchesSummary(vm, term)
        let bridgeLine = vm.irBridge.isEmpty ? "IR Bridge not set up yet" : "Through the IR Bridge"
        let tvLine = hisense.paired && hisense.certificate != nil ? "Paired · over the network" : "Not set up yet"
        ForEach(Array(vm.menu.enumerated()), id: \.element) { index, id in
            if let page = vm.pages.first(where: { pageMenuId($0) == id }) {
                MenuEntry(title: page.title, glyph: "pad", line: pageLine(page), lineColor: term.dim, iconColor: term.accent(index)) { vm.openPage(page.id) }
            } else if let section = AppSection(rawValue: id) {
                let entry: (String, Color) = {
                    switch section {
                    case .switches: return switches
                    case .amp, .hdmi: return (bridgeLine, term.dim)
                    case .tvIr: return (tvLine, term.dim)
                    case .tv: return (tvVm.paired.map { "Paired with \($0.name)" } ?? "No stick paired yet", term.dim)
                    default: return ("", term.dim)
                    }
                }()
                MenuEntry(title: vm.title(section), glyph: glyphOf(section), line: entry.0, lineColor: entry.1, iconColor: term.accent(index)) { vm.open(section) }
            }
        }
    }

    private func glyphOf(_ s: AppSection) -> String {
        switch s {
        case .switches: return "power"
        case .amp: return "speaker"
        case .hdmi: return "input"
        default: return "tv"
        }
    }
}

/// A custom page's menu line: what it holds, by device.
func pageLine(_ page: CustomPage) -> String {
    if page.blocks.isEmpty { return "Empty · open it to add blocks" }
    var seen = [String]()
    for b in page.blocks {
        let t = b.kind.title.components(separatedBy: " · ").first ?? b.kind.title
        if !seen.contains(t) { seen.append(t) }
    }
    return seen.joined(separator: " · ")
}

/// The Switches line: "alive" colour when something is on, the warning colour when nothing answers.
@MainActor
func switchesSummary(_ vm: HomeModel, _ term: TermTheme) -> (String, Color) {
    let outputs = vm.outputs
    let known = outputs.filter { $0.reachable && $0.status != nil }
    let on = known.filter { $0.status?.on == true }.count
    let watts = known.reduce(0.0) { $0 + ($1.status?.watts ?? 0) }
    if outputs.isEmpty { return ("No devices yet", term.dim) }
    if vm.allUnreachable { return ("⚠ Can't reach the devices", term.warn) }
    if known.isEmpty { return ("\(outputs.count) outputs", term.dim) }
    return ("\(on) of \(outputs.count) on · \(formatWatts(watts))", on > 0 ? term.primary : term.dim)
}

/// One entry: a pane with the section's icon (glass), its title and status line, and a chevron.
private struct MenuEntry: View {
    @Environment(\.term) private var term
    let title: String
    let glyph: String
    let line: String
    let lineColor: Color
    let iconColor: Color
    let onClick: () -> Void

    var body: some View {
        Button(action: onClick) {
            HStack(spacing: 14) {
                if !term.crt {
                    Glyph(name: glyph, color: iconColor, size: 22)
                        .frame(width: Dimens.iconBox, height: Dimens.iconBox)
                        .background(Circle().fill(term.surface))
                        .overlay(Circle().strokeBorder(term.palette.stripes != nil ? iconColor.opacity(0.55) : term.primary.opacity(0.30), lineWidth: 1))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(term.font(term.crt ? 22 : 19, bold: !term.crt)).foregroundColor(term.text).lineLimit(1)
                    Text(term.crt ? line.uppercased() : line).font(term.font(13)).foregroundColor(lineColor).lineLimit(1)
                        .textGlow(lineColor, on: term.crt && lineColor == term.primary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Glyph(name: "right", color: term.primary, size: 22, strokeWidth: 2.6)
            }
            .padding(.horizontal, Dimens.rowPadding).padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: Dimens.menuEntryHeight)
            .pane()
            .contentShape(term.controlShape)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(line)")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("menu-" + title)
    }
}
