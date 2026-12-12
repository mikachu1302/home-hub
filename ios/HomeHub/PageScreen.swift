import SwiftUI
import HomeHubCore

/// A page the user built from blocks (docs/DESIGN.md, "Custom pages"). With more than one section, everything under
/// the header swipes sideways between them, with tv-remote's dots below. "Edit" holds the page's name, the sections
/// and their blocks, and "Delete this page". A new, empty page opens in edit mode.
struct CustomPageScreen: View {
    @EnvironmentObject private var vm: HomeModel
    @EnvironmentObject private var tvVm: RemoteViewModel
    /// The TV page's view model: connected while this page shows the TV's blocks.
    @EnvironmentObject private var hisense: TvViewModel
    @Environment(\.term) private var term
    @StateObject private var pageDrag = PageDragState()
    @State private var editing: Bool?
    /// The section on screen; the editor opens at it and the page returns to it after editing.
    @State private var shown = 0
    @State private var dialog: PageDialog?
    @State private var editor: PageEditor?

    private enum PageDialog { case removeSection, deletePage }

    /// What the editor's full-screen picker shows. One cover for both, so "add an action" can go on to its steps.
    private enum PageEditor: Identifiable {
        case addBlock, steps(actionId: String)
        var id: String { "editor" }
    }

    var body: some View {
        if let page = vm.page {
            let index = min(max(shown, 0), page.sections.count - 1)
            ZStack {
                content(page, index)
                dialogView(page, index)
            }
            .environmentObject(pageDrag)
            .fullScreenCover(item: $editor) { e in
                editorView(e, page, index).themed(term).environmentObject(vm)
            }
            .backHandler(enabled: isEditing(page)) { editing = false }
            .onAppear { if editing == nil { editing = page.blocks.isEmpty || (Demo.enabled && Demo.editing) } }
            .onChange(of: editing) { vm.pageEditing = $0 == true }
            .onDisappear { vm.pageEditing = false }
        } else {
            Color.clear.onAppear { vm.back() }
        }
    }

    private func isEditing(_ page: CustomPage) -> Bool { editing ?? page.blocks.isEmpty }

    @ViewBuilder private func content(_ page: CustomPage, _ index: Int) -> some View {
        let isEditing = isEditing(page)
        let needs = PageNeeds(page)
        let ready = !vm.irBridge.isEmpty
        let line: (String?, Color?) = isEditing ? (nil, nil) : status(page, needs, ready: ready)
        let header = PageHeader(page.title, status: line.0, statusColor: line.1) {
            HeaderTextKey(description: isEditing ? "Done editing" : "Edit this page", text: isEditing ? "Done" : "Edit") { editing = !isEditing }
        }
        Group {
            if isEditing || page.sections.count <= 1 {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        header
                        if isEditing {
                            EditPage(page: page, index: index, select: { shown = $0 }, onAddBlock: { editor = .addBlock },
                                     onSteps: { editor = .steps(actionId: $0) }, onRemoveSection: { dialog = .removeSection },
                                     onDelete: { dialog = .deletePage })
                        } else {
                            notices(needs, ready: ready)
                            blockList(page.blocks)
                        }
                    }
                    .padding(.init(top: Dimens.topPadding, leading: 16, bottom: 32, trailing: 16))
                }
            } else {
                VStack(spacing: 10) {
                    header
                    notices(needs, ready: ready)
                    SwipePager(count: page.sections.count, page: $shown, spacing: 16) { i in
                        ScrollView { blockList(page.sections[i].blocks).padding(.top, 4).padding(.bottom, 8) }
                    }
                    PagerDots(count: page.sections.count, page: $shown) { "Section \($0 + 1)" }
                }
                .padding(.init(top: Dimens.topPadding, leading: 16, bottom: 16, trailing: 16))
            }
        }
        // Switch blocks are polled; the stick stays connected while the page shows its blocks or steps, the TV while
        // it shows the TV's blocks.
        .modifier(PollDevices(enabled: page.blocks.contains { $0.kind == .switchOutput }, withConfig: false))
        .modifier(ConnectWhileVisible(enabled: needs.stick && !isEditing))
        .modifier(ConnectTvWhileVisible(enabled: needs.tvRemote && !isEditing))
    }

    private func blockList(_ blocks: [Block]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, b in BlockView(block: b) }
        }
    }

    /// An action's progress or result first; then IR blocks: the last key's fate; only Android TV blocks: the stick;
    /// only the TV's blocks: the TV.
    private func status(_ page: CustomPage, _ needs: PageNeeds, ready: Bool) -> (String?, Color?) {
        if let run = vm.actionRun, run.pageId == page.id {
            return (run.text, !run.done ? term.dim : run.failed ? term.warn : term.primary)
        }
        if needs.hasIr { return (irStatusText(vm.irStatus, ready: ready), irStatusColor(vm.irStatus, term)) }
        if needs.hasAtv {
            switch tvVm.link {
            case .connected: return ("Connected to \(tvVm.paired?.name ?? "the stick")", term.primary)
            case .connecting: return ("Connecting…", term.dim)
            case .retrying: return ("Can't reach the stick, retrying", term.warn)
            case .pinChanged: return ("Certificate changed, pair again on the Android TV page", term.warn)
            case .pairAgain: return ("The stick doesn't know this phone, pair again in Settings > Android TV", term.warn)
            case .idle: return ("Not connected", term.dim)
            }
        }
        if needs.hasTv {
            let line = tvStatus(hisense.link, hisense.state, term)
            return (line.0, line.1)
        }
        return (nil, nil)
    }

    @ViewBuilder private func notices(_ needs: PageNeeds, ready: Bool) -> some View {
        if needs.bridge && !ready { Notice(text: "Set up the IR Bridge in Settings first.") }
        if needs.stick && tvVm.paired == nil { Notice(text: "Pair the Android TV stick on its page first.") }
        tvNotices(needs)
        // With IR blocks the header shows the IR status, so the stick's connection problems go here.
        if needs.hasAtv && needs.hasIr && tvVm.paired != nil {
            if tvVm.link == .retrying { Notice(text: "Can't reach the stick, retrying.") }
            if tvVm.link == .pinChanged { Notice(text: "The stick's certificate changed: pair again on the Android TV page.") }
            if tvVm.link == .pairAgain { Notice(text: "The stick doesn't know this phone: pair again in Settings > Android TV.") }
        }
    }

    @ViewBuilder private func tvNotices(_ needs: PageNeeds) -> some View {
        let set = hisense.paired && hisense.certificate != nil
        if needs.hasTv && !set { Notice(text: "Set up the TV on its page first.") }
        // The header shows one status; the TV's connection problems go here when it shows another.
        if needs.hasTv && set && (needs.hasIr || needs.hasAtv) {
            if hisense.link == .retrying { Notice(text: "Can't reach the TV, retrying.") }
            if hisense.link == .pairAgain || hisense.link == .certificateChanged { Notice(text: "The TV needs pairing again: open the TV page.") }
        }
    }

    // MARK: editing: dialogs and pickers over the whole screen

    private func setSection(_ page: CustomPage, _ index: Int, _ section: PageSection) {
        var p = page
        p.sections[index] = section
        vm.updatePage(p)
    }

    private func removeSection(_ page: CustomPage, _ index: Int) {
        var p = page
        p.sections.remove(at: index)
        vm.updatePage(p)
        shown = max(index - 1, 0)
    }

    @ViewBuilder private func dialogView(_ page: CustomPage, _ index: Int) -> some View {
        switch dialog {
        case .removeSection:
            Dialog(title: "Remove section \(index + 1)?", onDismiss: { dialog = nil }) {
                TText("Its \(page.sections[index].blocks.count) blocks go with it.", color: term.dim)
            } buttons: {
                TButton(kind: .text, action: { dialog = nil }) { Text("Cancel") }
                TButton(kind: .text, action: { dialog = nil; removeSection(page, index) }) { Text("Remove").foregroundColor(term.warn) }
            }
        case .deletePage:
            DeletePageDialog(title: page.title, onDelete: { dialog = nil; vm.deletePage(page.id) }, onCancel: { dialog = nil })
        case nil:
            EmptyView()
        }
    }

    @ViewBuilder private func editorView(_ e: PageEditor, _ page: CustomPage, _ index: Int) -> some View {
        let section = page.sections[index]
        switch e {
        case .addBlock:
            AddBlockDialog(section: section, onAdd: { block in
                setSection(page, index, PageSection(section.blocks + [block]))
                // A new action opens its steps at once; anything else closes the picker.
                editor = block.action.map { .steps(actionId: $0.id) }
            }, onDismiss: { editor = nil })
        case .steps(let id):
            if let action = section.blocks.first(where: { $0.action?.id == id })?.action {
                ActionEditor(action: action, tvSources: hisense.sources, onChange: { a in
                    setSection(page, index, PageSection(section.blocks.map { $0.action?.id == a.id ? Block(.action, action: a) : $0 }))
                }, onDone: { editor = nil })
            }
        }
    }
}

/// What a page's blocks and actions talk to.
private struct PageNeeds {
    /// Blocks for the IR Bridge (amplifier, HDMI Switch).
    let hasIr: Bool
    let hasAtv: Bool
    /// Blocks for the Hisense TV over its own protocol.
    let hasTv: Bool
    let bridge: Bool
    let stick: Bool
    /// The TV's own remote is used: by its blocks, by an action's TV steps, or by the Android TV volume block once the
    /// TV is paired.
    let tvRemote: Bool

    init(_ page: CustomPage) {
        let kinds = page.blocks.map(\.kind)
        hasIr = kinds.contains { $0 != .switchOutput && $0 != .action && !$0.androidTv && !$0.tv }
        hasTv = kinds.contains { $0.tv }
        hasAtv = kinds.contains { $0.androidTv }
        // Actions need the bridge or the stick only for their steps of that kind.
        let steps = Set(page.blocks.compactMap(\.action).flatMap(\.steps).map(\.kind))
        bridge = hasIr || steps.contains(.ir)
        stick = hasAtv || steps.contains(.stickOn) || steps.contains(.stickOff)
        let tvSteps: Set<StepKind> = [.tvWake, .tvOff, .tvInput, .tvKey]
        tvRemote = hasTv || kinds.contains(.atvVolume) || !steps.isDisjoint(with: tvSteps)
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
                    AndroidTvBlock(kind: block.kind, onAddApp: { vm.openSettings(.apps, from: .page) })
                } else if block.kind.tv {
                    TvBlock(kind: block.kind, wake: { tvVm.wakeTv() })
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
                IrRepeatKey(key: AmpKeys.volumeDown, text: "−")
                IrKeyButton(key: AmpKeys.mute, crtText: "MUTE", glyph: "speaker-off", height: term.key(64))
                IrRepeatKey(key: AmpKeys.volumeUp, text: "+")
            }
        case .ampKeys:
            HStack(spacing: gap) {
                IrKeyButton(key: AmpKeys.power, crtText: "PWR", glyph: "power", height: term.key(60)).frame(maxWidth: .infinity)
                IrKeyButton(key: AmpKeys.inputPrevious, crtText: "‹ INPUT", glyph: nil, height: term.key(60), glassText: "‹ Input").frame(maxWidth: .infinity)
                IrKeyButton(key: AmpKeys.inputNext, crtText: "INPUT ›", glyph: nil, height: term.key(60), glassText: "Input ›").frame(maxWidth: .infinity)
            }
        case .hdmi:
            HStack(spacing: gap) {
                ForEach(Array(HdmiKeys.inputs.enumerated()), id: \.offset) { i, key in
                    IrKeyButton(key: key, crtText: "\(i + 1)", glyph: nil, height: term.key(60), fontSize: 22,
                                tint: term.palette.stripes != nil ? term.accent(i) : nil)
                }
                IrKeyButton(key: HdmiKeys.next, crtText: "NEXT", glyph: nil, height: term.key(60), glassText: "Next", look: .primary)
                    .frame(width: 72)
            }
        default:
            EmptyView()
        }
    }
}

/// An action: one wide key with its name, the steps in small print under it. Runs on release (a swipe runs nothing).
private struct ActionKey: View {
    @EnvironmentObject private var vm: HomeModel
    @EnvironmentObject private var tvVm: RemoteViewModel
    @EnvironmentObject private var hisense: TvViewModel
    @Environment(\.term) private var term
    let action: Action

    var body: some View {
        let running = vm.actionRun.map { $0.actionId == action.id && !$0.done } == true
        let steps = action.steps.map { s in stepTitle(s) { key in vm.outputs.first { $0.key == key }?.name } }.joined(separator: " · ")
        VStack(alignment: .leading, spacing: 6) {
            KeyButton(description: "Run \(action.name)" + (steps.isEmpty ? ", no steps yet" : ": \(steps)"), height: term.key(64), look: .primary,
                      identifier: "action-" + action.name, onClick: { vm.runAction(action, tv: tvVm, hisense: hisense) }) { color in
                let name = running ? "\(action.name) …" : action.name
                Text(term.crt ? name.uppercased() : name).font(term.font(18, bold: !term.crt)).foregroundColor(color).lineLimit(1)
            }
            .disabled(action.steps.isEmpty || running)
            TText(steps.isEmpty ? "No steps yet: add them under Edit." : steps, size: 12, color: term.dim).lineLimit(2)
        }
    }
}

// MARK: - editing

/// The page's name, its sections (one tab each) and the blocks of the section chosen. The pickers and dialogs are
/// drawn by `CustomPageScreen`, over the whole screen.
private struct EditPage: View {
    @EnvironmentObject private var vm: HomeModel
    @Environment(\.term) private var term
    let page: CustomPage
    let index: Int
    let select: (Int) -> Void
    let onAddBlock: () -> Void
    let onSteps: (String) -> Void
    let onRemoveSection: () -> Void
    let onDelete: () -> Void
    @State private var title: String

    init(page: CustomPage, index: Int, select: @escaping (Int) -> Void, onAddBlock: @escaping () -> Void, onSteps: @escaping (String) -> Void,
         onRemoveSection: @escaping () -> Void, onDelete: @escaping () -> Void) {
        self.page = page; self.index = index; self.select = select; self.onAddBlock = onAddBlock; self.onSteps = onSteps
        self.onRemoveSection = onRemoveSection; self.onDelete = onDelete
        _title = State(initialValue: page.title)
    }

    var body: some View {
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
                        FilterChipView(label: page.sections.count == 1 ? "Page" : "Section \(i + 1)", selected: i == index) { select(i) }
                    }
                    TButton(kind: .text, action: {
                        var p = page
                        p.sections.append(PageSection())
                        vm.updatePage(p)
                        select(page.sections.count)
                    }) { Text("+ Section") }
                }
            }
            if page.sections.count > 1 {
                // Next to the tabs, where the section is chosen.
                HStack {
                    TText("Swipe between sections on the page.", size: 12, color: term.dim).frame(maxWidth: .infinity, alignment: .leading)
                    TButton(kind: .text, action: {
                        if section.blocks.isEmpty {
                            var p = page
                            p.sections.remove(at: index)
                            vm.updatePage(p)
                            select(max(index - 1, 0))
                        } else {
                            onRemoveSection()
                        }
                    }) { Text("Remove section \(index + 1)").foregroundColor(term.warn) }
                }
            }
            if section.blocks.isEmpty {
                TText("No blocks yet.", size: 13, color: term.dim)
            } else {
                ReorderableList(items: section.blocks, keyOf: { $0.kind.id + "/" + $0.output + "/" + ($0.action?.id ?? "") }, nameOf: blockName,
                                onMove: { from, delta in setBlocks(moved(section.blocks, from, delta)) }) { block in
                    TText(blockName(block), size: 15).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    if let a = block.action { TButton(kind: .text, action: { onSteps(a.id) }) { Text("Steps") } }
                    TButton(kind: .text, action: { setBlocks(section.blocks.filter { $0 != block }) }) { Text("Remove") }
                }
            }
            TButton(action: onAddBlock) { Text("+ Add block").frame(maxWidth: .infinity, minHeight: 44) }
                .accessibilityIdentifier("add-block")
            TButton(kind: .text, action: onDelete) { Text("Delete this page").foregroundColor(term.warn).frame(maxWidth: .infinity) }
        }
    }

    private func setBlocks(_ blocks: [Block]) {
        var p = page
        p.sections[index] = PageSection(blocks)
        vm.updatePage(p)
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
private enum StepPick { case none, kind, switchOn, switchOff, wait, tvInput }

/// An action's name and steps. Steps run top to bottom; "↑" moves one up, "✕" removes it. Changes are saved at once.
private struct ActionEditor: View {
    @EnvironmentObject private var vm: HomeModel
    @Environment(\.term) private var term
    let action: Action
    /// The TV's inputs under the names set on the TV, as it last listed them.
    let tvSources: [VidaaSource]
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
            case .tvInput: return "Which input?"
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
            case .tvInput:
                if tvSources.isEmpty { TText("Open the TV page with the TV on to list its inputs.", color: term.dim) }
                PickList(rows: inputRows())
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
            TText("Amp power toggles: run it with the amp off.", size: 12, color: term.dim)
        }
    }

    private func kindRows() -> [(String, () -> Void)] {
        var rows: [(String, () -> Void)] = [
            ("Android TV on", { add(Step(.stickOn)) }),
            ("Android TV off", { add(Step(.stickOff)) }),
            ("TV on", { add(Step(.tvWake)) }),
            ("TV off", { add(Step(.tvOff)) }),
            ("TV input…", { pick = .tvInput }),
        ]
        for k in actionTvKeys {
            let code = k.key.code
            rows.append((k.title, { add(Step(.tvKey, key: code)) }))
        }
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

    private func inputRows() -> [(String, () -> Void)] {
        tvSources.map { source in
            let id = source.id, label = source.label
            return (label, { add(Step(.tvInput, key: id, name: label)) })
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
