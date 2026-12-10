import SwiftUI
import HomeHubCore

/// A page the user built from blocks (docs/DESIGN.md, "Custom pages"). With more than one section, everything under
/// the header swipes sideways between them, with tv-remote's dots below. "Edit" holds the page's name, the sections
/// and their blocks, and "Delete this page". A new, empty page opens in edit mode.
struct CustomPageScreen: View {
    @EnvironmentObject private var vm: HomeModel
    @EnvironmentObject private var tvVm: RemoteViewModel
    @Environment(\.term) private var term
    @StateObject private var pageDrag = PageDragState()
    @State private var editing: Bool?
    /// The section on screen; the editor opens at it and the page returns to it after editing.
    @State private var shown = 0

    var body: some View {
        if let page = vm.page {
            content(page)
                .environmentObject(pageDrag)
                .onAppear { if editing == nil { editing = page.blocks.isEmpty || (Demo.enabled && Demo.editing) } }
                .onChange(of: editing) { vm.pageEditing = $0 == true }
                .onDisappear { vm.pageEditing = false }
        } else {
            Color.clear.onAppear { vm.back() }
        }
    }

    @ViewBuilder private func content(_ page: CustomPage) -> some View {
        let isEditing = editing ?? page.blocks.isEmpty
        let kinds = Set(page.blocks.map(\.kind))
        let hasIr = page.blocks.contains { $0.kind != .switchOutput && $0.kind != .action && !$0.kind.androidTv }
        let hasAtv = page.blocks.contains { $0.kind.androidTv }
        // Actions need the bridge or the stick only for their steps of that kind.
        let actionSteps = Set(page.blocks.compactMap(\.action).flatMap(\.steps).map(\.kind))
        let needsBridge = hasIr || actionSteps.contains(.ir)
        let needsStick = hasAtv || actionSteps.contains(.stickOn) || actionSteps.contains(.stickOff)
        let ready = !vm.irBridge.isEmpty
        let header = PageHeader(page.title, status: isEditing ? nil : status(page, hasIr: hasIr, hasAtv: hasAtv, ready: ready).0,
                                statusColor: status(page, hasIr: hasIr, hasAtv: hasAtv, ready: ready).1) {
            HeaderTextKey(description: isEditing ? "Done editing" : "Edit this page", text: isEditing ? "Done" : "Edit") { editing = !isEditing }
        }
        Group {
            if isEditing || page.sections.count <= 1 {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        header
                        if isEditing {
                            EditPage(page: page, current: $shown)
                        } else {
                            notices(needsBridge: needsBridge, needsStick: needsStick, hasAtv: hasAtv, hasIr: hasIr, ready: ready)
                            ForEach(Array(page.blocks.enumerated()), id: \.offset) { _, b in BlockView(block: b) }
                        }
                    }
                    .padding(.init(top: Dimens.topPadding, leading: 16, bottom: 32, trailing: 16))
                }
            } else {
                VStack(spacing: 10) {
                    header
                    notices(needsBridge: needsBridge, needsStick: needsStick, hasAtv: hasAtv, hasIr: hasIr, ready: ready)
                    SectionPager(sections: page.sections, shown: $shown)
                }
                .padding(.init(top: Dimens.topPadding, leading: 16, bottom: 16, trailing: 16))
            }
        }
        .modifier(PageConnections(switches: kinds.contains(.switchOutput), stick: needsStick && !isEditing))
    }

    /// An action's progress or result first; then IR blocks: the last key's fate; only Android TV blocks: the stick.
    private func status(_ page: CustomPage, hasIr: Bool, hasAtv: Bool, ready: Bool) -> (String?, Color?) {
        if let run = vm.actionRun, run.pageId == page.id {
            return (run.text, !run.done ? term.dim : run.failed ? term.warn : term.primary)
        }
        if hasIr { return (irStatusText(vm.irStatus, ready: ready), irStatusColor(vm.irStatus, term)) }
        if hasAtv {
            switch tvVm.link {
            case .connected: return ("Connected to \(tvVm.paired?.name ?? "the stick")", term.primary)
            case .connecting: return ("Connecting…", term.dim)
            case .retrying: return ("Can't reach the stick, retrying", term.warn)
            case .pinChanged: return ("Certificate changed, pair again on the Android TV page", term.warn)
            case .idle: return ("Not connected", term.dim)
            }
        }
        return (nil, nil)
    }

    @ViewBuilder private func notices(needsBridge: Bool, needsStick: Bool, hasAtv: Bool, hasIr: Bool, ready: Bool) -> some View {
        if needsBridge && !ready { Notice(text: "Set up the IR Bridge in Settings first.") }
        if needsStick && tvVm.paired == nil { Notice(text: "Pair the Android TV stick on its page first.") }
        // With IR blocks the header shows the IR status, so the stick's connection problems go here.
        if hasAtv && hasIr && tvVm.paired != nil {
            if tvVm.link == .retrying { Notice(text: "Can't reach the stick, retrying.") }
            if tvVm.link == .pinChanged { Notice(text: "The stick's certificate changed: pair again on the Android TV page.") }
        }
    }
}

/// Polls the page's switches, and keeps the stick connected while the page shows Android TV blocks or stick steps.
private struct PageConnections: ViewModifier {
    let switches: Bool
    let stick: Bool

    func body(content: Content) -> some View {
        if switches && stick {
            content.modifier(PollDevices(withConfig: false)).modifier(ConnectWhileVisible())
        } else if switches {
            content.modifier(PollDevices(withConfig: false))
        } else if stick {
            content.modifier(ConnectWhileVisible())
        } else {
            content
        }
    }
}

/// The sections side by side; a swipe moves between them (a touch that starts a swipe presses no key), dots below.
private struct SectionPager: View {
    @EnvironmentObject private var pageDrag: PageDragState
    @Environment(\.term) private var term
    let sections: [PageSection]
    @Binding var shown: Int
    @State private var dragX: CGFloat = 0
    @State private var swiping = false

    var body: some View {
        let count = sections.count
        let page = min(max(shown, 0), count - 1)
        VStack(spacing: 6) {
            GeometryReader { proxy in
                let width = proxy.size.width + 16
                HStack(spacing: 16) {
                    ForEach(Array(sections.enumerated()), id: \.offset) { i, section in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                ForEach(Array(section.blocks.enumerated()), id: \.offset) { _, b in BlockView(block: b) }
                            }
                            .padding(.top, 4).padding(.bottom, 8)
                        }
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .accessibilityHidden(i != page)
                    }
                }
                .environment(\.swipeable, true)
                .offset(x: -CGFloat(page) * width + dragX)
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .leading)
                .clipped()
                .contentShape(Rectangle())
                .simultaneousGesture(
                    DragGesture(minimumDistance: 8)
                        .onChanged { value in
                            if !swiping {
                                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                                swiping = true
                                pageDrag.dragging = true
                            }
                            var x = value.translation.width
                            if (page == 0 && x > 0) || (page == count - 1 && x < 0) { x /= 3 }
                            dragX = x
                        }
                        .onEnded { value in
                            defer { swiping = false; pageDrag.dragging = false }
                            guard swiping else { return }
                            var target = page
                            if value.translation.width < -proxy.size.width * 0.2 || value.predictedEndTranslation.width < -proxy.size.width * 0.5 { target += 1 }
                            if value.translation.width > proxy.size.width * 0.2 || value.predictedEndTranslation.width > proxy.size.width * 0.5 { target -= 1 }
                            withAnimation(.easeOut(duration: 0.22)) {
                                shown = min(max(target, 0), count - 1)
                                dragX = 0
                            }
                        }
                )
            }
            // tv-remote's dots: one per section, the current one a longer bar.
            HStack(spacing: 2) {
                ForEach(0..<count, id: \.self) { i in
                    let selected = i == page
                    Button { withAnimation(.easeOut(duration: 0.22)) { shown = i } } label: {
                        (term.crt ? AnyShape(Rectangle()) : AnyShape(Capsule()))
                            .fill(selected ? term.primary : term.palette.stripes != nil ? term.accent(i) : term.border)
                            .frame(width: selected ? 22 : 8, height: 8)
                            .frame(width: 36, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Section \(i + 1) of \(count)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .frame(height: 24)
        }
    }
}

// MARK: - blocks

struct BlockView: View {
    @EnvironmentObject private var vm: HomeModel
    @EnvironmentObject private var tvVm: RemoteViewModel
    @Environment(\.term) private var term
    let block: Block

    var body: some View {
        let gap: CGFloat = term.crt ? 6 : 8
        if block.kind == .switchOutput {
            if let o = vm.outputs.first(where: { $0.key == block.output }) {
                OutputRow(o: o, showRoom: true, onToggle: { vm.toggle(o) }, onEdit: nil)
            } else {
                Notice(text: "This switch is no longer in the device list.")
            }
        } else if let action = block.action {
            ActionKey(action: action)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                let label = block.kind.title.components(separatedBy: " · ").first ?? block.kind.title
                TText(term.crt ? label.uppercased() : label, size: 12, color: term.dim)
                if block.kind.androidTv {
                    AndroidTvBlock(kind: block.kind, onAddApp: { vm.openSettings("App shortcuts", from: .page) })
                } else {
                    irBlock(gap).disabled(vm.irBridge.isEmpty)
                }
            }
        }
    }

    @ViewBuilder private func irBlock(_ gap: CGFloat) -> some View {
        switch block.kind {
        case .ampVolume:
            HStack(spacing: gap) {
                repeatKey(AmpKeys.volumeDown, "−")
                IrKeyButton(key: AmpKeys.mute, crtText: "MUTE", glyph: "speaker-off", height: 64)
                repeatKey(AmpKeys.volumeUp, "+")
            }
        case .ampKeys:
            HStack(spacing: gap) {
                IrKeyButton(key: AmpKeys.power, crtText: "PWR", glyph: "power", height: 60).frame(maxWidth: .infinity)
                IrKeyButton(key: AmpKeys.inputPrevious, crtText: "‹ INPUT", glyph: nil, height: 60, glassText: "‹ Input").frame(maxWidth: .infinity).layoutPriority(1)
                IrKeyButton(key: AmpKeys.inputNext, crtText: "INPUT ›", glyph: nil, height: 60, glassText: "Input ›").frame(maxWidth: .infinity).layoutPriority(1)
            }
        case .tvIrPad:
            DPad { key, repeated in vm.press(key, repeated: repeated) }.frame(height: 250)
            HStack(spacing: gap) { IrClusterKey(key: TvIrKeys.back, crtText: "BACK", glyph: "back") }
        case .tvIrKeys:
            HStack(spacing: gap) {
                IrClusterKey(key: TvIrKeys.power, crtText: "PWR", glyph: "power")
                IrClusterKey(key: TvIrKeys.source, crtText: "SOURCE", glyph: nil)
                IrClusterKey(key: TvIrKeys.mute, crtText: "MUTE", glyph: "speaker-off")
            }
        case .tvIrVolume:
            IrVolumeRow(down: TvIrKeys.volumeDown, up: TvIrKeys.volumeUp)
        case .hdmi:
            HStack(spacing: gap) {
                ForEach(Array(HdmiKeys.inputs.enumerated()), id: \.offset) { i, key in
                    IrKeyButton(key: key, crtText: "\(i + 1)", glyph: nil, height: 60, fontSize: 22,
                                tint: term.palette.stripes != nil ? term.accent(i) : nil)
                }
                IrKeyButton(key: HdmiKeys.next, crtText: "NEXT", glyph: nil, height: 60, glassText: "Next", look: .primary).layoutPriority(1)
            }
        default:
            EmptyView()
        }
    }

    /// A volume key that repeats while held (tv-remote's rocker keys, side by side).
    private func repeatKey(_ key: IrKey, _ text: String) -> some View {
        KeyButton(description: key.label, height: 64, repeats: true, repeatEvery: irRepeatMs, look: .primary, shape: term.crt ? nil : .round,
                  identifier: "ir-" + key.bridgeName, onPress: { vm.press(key, repeated: $0) }) { color in
            Text(text).font(term.font(32, bold: true)).foregroundColor(color)
        }
    }
}

/// An action: one wide key with its name, the steps in small print under it. Runs on release (a swipe runs nothing).
private struct ActionKey: View {
    @EnvironmentObject private var vm: HomeModel
    @EnvironmentObject private var tvVm: RemoteViewModel
    @Environment(\.term) private var term
    let action: Action

    var body: some View {
        let running = vm.actionRun.map { $0.actionId == action.id && !$0.done } == true
        let steps = action.steps.map { s in stepTitle(s) { key in vm.outputs.first { $0.key == key }?.name } }.joined(separator: " · ")
        VStack(alignment: .leading, spacing: 6) {
            KeyButton(description: "Run \(action.name)" + (steps.isEmpty ? ", no steps yet" : ": \(steps)"), height: 64, look: .primary,
                      identifier: "action-" + action.name, onClick: { vm.runAction(action, tv: tvVm) }) { color in
                let name = running ? "\(action.name) …" : action.name
                Text(term.crt ? name.uppercased() : name).font(term.font(18, bold: !term.crt)).foregroundColor(color).lineLimit(1)
            }
            .disabled(action.steps.isEmpty || running)
            TText(steps.isEmpty ? "No steps yet: add them under Edit." : steps, size: 12, color: term.dim).lineLimit(2)
        }
    }
}

// MARK: - editing

private struct EditPage: View {
    @EnvironmentObject private var vm: HomeModel
    @Environment(\.term) private var term
    let page: CustomPage
    @Binding var current: Int
    @State private var title = ""
    @State private var adding = false
    @State private var deleting = false
    @State private var removingSection = false
    /// The action whose steps are being edited (its id).
    @State private var editingAction: String?

    var body: some View {
        let index = min(max(current, 0), page.sections.count - 1)
        let section = page.sections[index]
        VStack(alignment: .leading, spacing: 14) {
            TField(label: "Name", text: Binding(get: { title }, set: { t in
                title = t
                let clean = t.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { var p = page; p.title = clean; vm.updatePage(p) }
            }))
            // Sections: one tab each; the page swipes between them.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(0..<page.sections.count, id: \.self) { i in
                        FilterChipView(label: page.sections.count == 1 ? "Page" : "Section \(i + 1)", selected: i == index) { current = i }
                    }
                    TButton(kind: .text, action: {
                        var p = page
                        p.sections.append(PageSection())
                        vm.updatePage(p)
                        current = page.sections.count
                    }) { Text("+ Section") }
                }
            }
            if page.sections.count > 1 {
                HStack {
                    TText("Swipe between sections on the page.", size: 12, color: term.dim).frame(maxWidth: .infinity, alignment: .leading)
                    TButton(kind: .text, action: { if section.blocks.isEmpty { removeSection(index) } else { removingSection = true } }) {
                        Text("Remove section \(index + 1)").foregroundColor(term.warn)
                    }
                }
            }
            if section.blocks.isEmpty {
                TText("No blocks yet.", size: 13, color: term.dim)
            } else {
                ReorderableList(items: section.blocks, keyOf: { $0.kind.id + "/" + $0.output + "/" + ($0.action?.id ?? "") }, nameOf: blockName,
                                onMove: { from, delta in setSection(index, PageSection(moved(section.blocks, from, delta))) }) { block in
                    TText(blockName(block), size: 15).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    if let a = block.action { TButton(kind: .text, action: { editingAction = a.id }) { Text("Steps") } }
                    TButton(kind: .text, action: { setSection(index, PageSection(section.blocks.filter { $0 != block })) }) { Text("Remove") }
                }
            }
            TButton(action: { adding = true }) { Text("+ Add block").frame(maxWidth: .infinity, minHeight: 44) }
                .accessibilityIdentifier("add-block")
            TButton(kind: .text, action: { deleting = true }) { Text("Delete this page").foregroundColor(term.warn).frame(maxWidth: .infinity) }
        }
        .onAppear { title = page.title }
        .overlay {
            // The dialogs cover the whole screen, above the scrolling editor.
            Color.clear
                .fullScreenCover(isPresented: $adding) {
                    AddBlockDialog(section: section, onAdd: { block in
                        setSection(index, PageSection(section.blocks + [block]))
                        adding = false
                        editingAction = block.action?.id // a new action opens its steps at once
                    }, onDismiss: { adding = false })
                    .themed(term)
                    .environmentObject(vm)
                }
                .fullScreenCover(isPresented: Binding(get: { editingAction != nil }, set: { if !$0 { editingAction = nil } })) {
                    if let block = section.blocks.first(where: { $0.action?.id == editingAction }), let action = block.action {
                        ActionEditor(action: action, onChange: { a in
                            setSection(index, PageSection(section.blocks.map { $0.action?.id == a.id ? Block(.action, action: a) : $0 }))
                        }, onDone: { editingAction = nil })
                        .themed(term)
                        .environmentObject(vm)
                    }
                }
        }
        .overlay {
            if removingSection {
                Dialog(title: "Remove section \(index + 1)?") {
                    TText("Its \(section.blocks.count) blocks go with it.", color: term.dim)
                } buttons: {
                    TButton(kind: .text, action: { removingSection = false }) { Text("Cancel") }
                    TButton(kind: .text, action: { removingSection = false; removeSection(index) }) { Text("Remove").foregroundColor(term.warn) }
                }
            }
            if deleting {
                Dialog(title: "Delete \"\(page.title)\"?") {
                    TText("Devices are not affected.", color: term.dim)
                } buttons: {
                    TButton(kind: .text, action: { deleting = false }) { Text("Cancel") }
                    TButton(kind: .text, action: { deleting = false; vm.deletePage(page.id) }) { Text("Delete").foregroundColor(term.warn) }
                }
            }
        }
    }

    private func setSection(_ index: Int, _ s: PageSection) {
        var p = page
        p.sections[index] = s
        vm.updatePage(p)
    }

    private func removeSection(_ index: Int) {
        var p = page
        p.sections.remove(at: index)
        vm.updatePage(p)
        current = max(index - 1, 0)
    }

    private func blockName(_ block: Block) -> String {
        if block.kind == .switchOutput { return "Switch · " + (vm.outputs.first { $0.key == block.output }?.name ?? "removed output") }
        if let a = block.action { return a.name } // "Steps" next to it says what it is
        return block.kind.title
    }
}

extension View {
    /// A full-screen cover starts without the app's environment: give it the theme and background again.
    func themed(_ term: TermTheme) -> some View {
        ZStack { TermBackground(); self }
            .environment(\.term, term)
            .foregroundColor(term.text)
            .preferredColorScheme(.dark)
    }
}

/// A full-screen list of choices with a title and a back/close key (Android's dialogs with a tappable list).
private struct PickScreen<Content: View>: View {
    @Environment(\.term) private var term
    let title: String
    let closeText: String
    let onClose: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).font(term.font(20, bold: true)).foregroundColor(term.text).accessibilityAddTraits(.isHeader)
                Spacer()
                TButton(kind: .text, action: onClose) { Text(closeText) }
            }
            ScrollView { VStack(alignment: .leading, spacing: 0) { content() } }
        }
        .padding(20)
    }
}

/// Rows to tap.
private struct PickList: View {
    @Environment(\.term) private var term
    let rows: [(String, () -> Void)]

    var body: some View {
        ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
            if i > 0 { Rectangle().fill(term.border.opacity(0.6)).frame(height: 1) }
            Button(action: row.1) {
                Text(row.0).font(term.font(16)).foregroundColor(term.text).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

/// Blocks not in the section yet; "Switch" then asks which output. Each block appears once per section (actions and
/// switches as often as wanted).
private struct AddBlockDialog: View {
    @EnvironmentObject private var vm: HomeModel
    @Environment(\.term) private var term
    let section: PageSection
    let onAdd: (Block) -> Void
    let onDismiss: () -> Void
    @State private var pickOutput = false

    private func outputRows() -> [(String, () -> Void)] {
        let used = Set(section.blocks)
        var rows = [(String, () -> Void)]()
        for o in vm.outputs {
            let block = Block(.switchOutput, output: o.key)
            if used.contains(block) { continue }
            let name = o.room.isEmpty ? o.name : o.name + " · " + o.room
            rows.append((name, { onAdd(block) }))
        }
        return rows
    }

    private func kindRows() -> [(String, () -> Void)] {
        let used = Set(section.blocks)
        var rows = [(String, () -> Void)]()
        for kind in BlockKind.allCases where kind.needsOutput || kind == .action || !used.contains(Block(kind)) {
            let tap: () -> Void
            if kind.needsOutput {
                tap = { pickOutput = true }
            } else if kind == .action {
                tap = { onAdd(Block(kind, action: Action(id: vm.newActionId(), name: "Action"))) }
            } else {
                tap = { onAdd(Block(kind)) }
            }
            rows.append((kind.title, tap))
        }
        return rows
    }

    var body: some View {
        let rows = pickOutput ? outputRows() : kindRows()
        PickScreen(title: pickOutput ? "Which switch?" : "Add a block", closeText: pickOutput ? "Back" : "Close",
                   onClose: { if pickOutput { pickOutput = false } else { onDismiss() } }) {
            if rows.isEmpty {
                TText(pickOutput ? "Every switch is in this section already." : "Every block is in this section already.", color: term.dim)
            }
            PickList(rows: rows)
        }
    }
}

/// What the step picker shows: the list of step kinds, or the second choice for a switch or a wait.
private enum StepPick { case none, kind, switchOn, switchOff, wait }

/// An action's name and steps. Steps run top to bottom; "↑" moves one up, "✕" removes it. Changes are saved at once.
private struct ActionEditor: View {
    @EnvironmentObject private var vm: HomeModel
    @Environment(\.term) private var term
    let action: Action
    let onChange: (Action) -> Void
    let onDone: () -> Void
    @State private var name = ""
    @State private var pick = StepPick.none

    var body: some View {
        let title: String = {
            switch pick {
            case .none: return "Action"
            case .kind: return "Add a step"
            case .switchOn, .switchOff: return "Which switch?"
            case .wait: return "How long?"
            }
        }()
        PickScreen(title: title, closeText: pick == .none ? "Done" : "Back", onClose: { if pick == .none { onDone() } else { pick = .none } }) {
            switch pick {
            case .none: stepsList
            case .kind:
                PickList(rows: kindRows())
            case .switchOn, .switchOff:
                let kind: StepKind = pick == .switchOn ? .switchOn : .switchOff
                if vm.outputs.isEmpty { TText("No switches yet.", color: term.dim) }
                PickList(rows: outputRows(kind))
            case .wait:
                PickList(rows: waitRows())
            }
        }
        .onAppear { name = action.name }
    }

    @ViewBuilder private var stepsList: some View {
        let outputName: (String) -> String? = { key in vm.outputs.first { $0.key == key }?.name }
        VStack(alignment: .leading, spacing: 8) {
            TField(label: "Name", text: Binding(get: { name }, set: { t in
                name = t
                let clean = t.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { var a = action; a.name = clean; onChange(a) }
            }))
            if action.steps.isEmpty { TText("No steps yet.", size: 13, color: term.dim) }
            ForEach(Array(action.steps.enumerated()), id: \.offset) { i, step in
                let title = stepTitle(step, outputName)
                HStack {
                    TText("\(i + 1). \(title)", size: 15).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                    if i > 0 {
                        TButton(kind: .text, action: { var a = action; a.steps = moved(a.steps, i, -1); onChange(a) }) { Text("↑") }
                            .accessibilityLabel("Move \(title) up")
                    }
                    TButton(kind: .text, action: { var a = action; a.steps.remove(at: i); onChange(a) }) { Text("✕") }
                        .accessibilityLabel("Remove \(title)")
                }
            }
            TButton(action: { pick = .kind }) { Text("+ Step").frame(maxWidth: .infinity, minHeight: 44) }
            TText("Power over IR toggles: run it when the devices are off.", size: 12, color: term.dim)
        }
    }

    private func kindRows() -> [(String, () -> Void)] {
        var rows: [(String, () -> Void)] = [
            ("Android TV on", { add(Step(.stickOn)) }),
            ("Android TV off", { add(Step(.stickOff)) }),
            ("TV on (Wake-on-LAN)", { add(Step(.tvWake)) }),
        ]
        for k in actionIrKeys {
            let name = k.key.bridgeName
            rows.append((k.title, { add(Step(.ir, key: name)) }))
        }
        rows.append(("Switch on…", { pick = .switchOn }))
        rows.append(("Switch off…", { pick = .switchOff }))
        rows.append(("Wait…", { pick = .wait }))
        return rows
    }

    private func outputRows(_ kind: StepKind) -> [(String, () -> Void)] {
        vm.outputs.map { o in
            let key = o.key
            let name = o.room.isEmpty ? o.name : o.name + " · " + o.room
            return (name, { add(Step(kind, output: key)) })
        }
    }

    private func waitRows() -> [(String, () -> Void)] {
        [1, 2, 3, 5, 10, 15, 20, 30].map { seconds in ("\(seconds) s", { add(Step(.wait, seconds: seconds)) }) }
    }

    private func add(_ step: Step) {
        var a = action
        a.steps.append(step)
        onChange(a)
        pick = .none
    }
}
