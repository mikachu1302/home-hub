import SwiftUI
import HomeHubCore

/// A selectable chip (Android's FilterChip).
struct FilterChipView: View {
    @Environment(\.term) private var term
    let label: String
    let selected: Bool
    var icon: OutputIcon?
    let onClick: () -> Void

    var body: some View {
        Button(action: onClick) {
            HStack(spacing: 6) {
                if selected { Glyph(name: "check", color: term.primary, size: 14, strokeWidth: 2.6) }
                if let icon { OutputIconView(icon: icon, color: selected ? term.primary : term.dim, size: 18) }
                Text(label).font(term.font(14)).foregroundColor(selected ? term.text : term.dim).lineLimit(1)
            }
            .padding(.horizontal, 12).frame(minHeight: 34)
            .background(term.buttonShape.fill(selected ? term.primary.opacity(0.16) : Color.clear))
            .overlay(term.buttonShape.strokeBorder(selected ? term.primary : term.border, lineWidth: 1))
            .contentShape(term.buttonShape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The Switches page: every Shelly output with its state, by room or all, as rows or a grid; "Edit" for the order.
struct SwitchesScreen: View {
    @EnvironmentObject private var vm: HomeModel
    @Environment(\.term) private var term
    @State private var editing: String? = Demo.enabled && Demo.outputSheet ? Demo.devices[0].id + "/0" : nil
    @State private var arranging = Demo.enabled && Demo.editing

    var body: some View {
        let outputs = vm.outputs
        let grid = vm.switchLayout == .grid
        ZStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    let summary = switchesSummary(vm, term)
                    PageHeader(vm.title(.switches), status: summary.0, statusColor: summary.1) {
                        if !outputs.isEmpty {
                            HeaderTextKey(description: arranging ? "Done editing" : "Edit the order of the outputs", text: arranging ? "Done" : "Edit") { arranging.toggle() }
                        }
                    }
                    if vm.allUnreachable { ConnectionProblem(onRetry: vm.retryNow) }
                    if outputs.isEmpty {
                        TText("No devices yet. Find them on the home Wi-Fi first.")
                        TButton(action: { vm.open(.settings) }) { Text("Find devices") }
                    } else {
                        HStack(spacing: 8) {
                            FilterChipView(label: "By room", selected: vm.switchView == .rooms) { vm.showView(.rooms) }
                            FilterChipView(label: "All", selected: vm.switchView == .all) { vm.showView(.all) }
                            Spacer()
                            FilterChipView(label: "Grid", selected: grid) { vm.showLayout(grid ? .list : .grid) }
                        }
                        .padding(.bottom, 4)
                    }
                    if arranging && !outputs.isEmpty {
                        ArrangeContent()
                    } else if vm.switchView == .rooms {
                        ForEach(vm.roomGroups, id: \.room) { g in
                            Text(g.room ?? "Other").font(term.font(13, bold: true)).foregroundColor(term.dim)
                                .padding(.leading, 4).padding(.top, 12).padding(.bottom, 2)
                                .accessibilityAddTraits(.isHeader)
                            OutputItems(list: g.items, showRoom: false, grid: grid) { editing = $0 }
                        }
                    } else {
                        OutputItems(list: outputs, showRoom: true, grid: grid) { editing = $0 }
                    }
                    if !outputs.isEmpty && !arranging {
                        TText(grid ? "Tap to switch. Hold for name, room, icon and timers." : "Tap a name for name, room, icon and timers.",
                              size: 12, color: term.dim)
                            .padding(.horizontal, 4).padding(.vertical, 4)
                    }
                }
                .padding(.init(top: Dimens.topPadding, leading: Dimens.screenPadding, bottom: 32, trailing: Dimens.screenPadding))
            }
            if let key = editing, let current = outputs.first(where: { $0.key == key }) {
                TimerSheet(o: current, rooms: vm.rooms, onDismiss: { editing = nil }, onSave: { name, room, icon, config in
                    vm.save(current, name: name, room: room, icon: icon, config: config)
                    editing = nil
                })
            }
        }
        .modifier(PollDevices(withConfig: true))
        .backHandler(enabled: arranging) { arranging = false }
        .backHandler(enabled: editing != nil) { editing = nil }
    }
}

/// The outputs as full-width rows, or as compact cards two to a row.
private struct OutputItems: View {
    @EnvironmentObject private var vm: HomeModel
    let list: [OutputUi]
    let showRoom: Bool
    let grid: Bool
    let onEdit: (String) -> Void

    var body: some View {
        if grid {
            let pairs = stride(from: 0, to: list.count, by: 2).map { Array(list[$0..<min($0 + 2, list.count)]) }
            ForEach(pairs, id: \.first!.key) { pair in
                HStack(alignment: .top, spacing: 8) {
                    ForEach(pair) { o in
                        OutputCard(o: o, showRoom: showRoom, onToggle: { vm.toggle(o) }, onEdit: { onEdit(o.key) })
                    }
                    if pair.count == 1 { Color.clear.frame(maxWidth: .infinity) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            ForEach(list) { o in
                OutputRow(o: o, showRoom: showRoom, onToggle: { vm.toggle(o) }, onEdit: { onEdit(o.key) })
            }
        }
    }
}

private func stateLabel(_ o: OutputUi) -> String {
    let known = o.reachable && o.status != nil
    if o.busy { return "…" }
    if !known { return "–" }
    return o.status?.on == true ? "On" : "Off"
}

/// An output as a compact card: the whole card is the switch; holding it opens name, room, icon and timers. On glows
/// in the "alive" colour and says so in words.
private struct OutputCard: View {
    @Environment(\.term) private var term
    @Environment(\.haptics) private var haptics
    let o: OutputUi
    let showRoom: Bool
    let onToggle: () -> Void
    let onEdit: () -> Void

    var body: some View {
        let on = o.reachable && o.status?.on == true
        let known = o.reachable && o.status != nil
        let canSwitch = !o.busy && o.reachable
        let state = stateLabel(o)
        // Watts first: a long room name is cut off, never the reading.
        let detail = !o.reachable ? "No connection"
            : [o.status?.watts.map(formatWatts), showRoom && !o.room.isEmpty ? o.room : nil].compactMap { $0 }.joined(separator: " · ")
        let iconShape = term.crt ? term.controlShape : KeyShape.round
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                OutputIconView(icon: o.icon, color: on ? term.primary : term.dim, size: 20)
                    .frame(width: 36, height: 36)
                    .background(iconShape.fill(on ? term.primary.opacity(0.16) : term.bg))
                    .overlay(iconShape.strokeBorder(on ? term.primary : term.border, lineWidth: 1))
                Spacer()
                Text(term.crt ? state.uppercased() : state).font(term.font(term.crt ? 18 : 14, bold: !term.crt))
                    .foregroundColor(on ? term.primary : term.dim).textGlow(term.primary, on: on && term.crt)
            }
            // Every card the same height: the name always takes two lines, the detail line is always there.
            Text(o.name + "\n").font(term.font(term.crt ? 18 : 15, bold: !term.crt)).foregroundColor(term.text).lineLimit(2)
            Text(detail.isEmpty ? " " : detail).font(term.font(12)).foregroundColor(!o.reachable ? term.warn : term.dim).lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .pane(glowColor: on ? term.primary.opacity(0.6) : nil)
        .contentShape(term.controlShape)
        .onTapGesture {
            guard canSwitch else { return }
            if haptics { Haptics.tap() }
            onToggle()
        }
        .onLongPressGesture {
            if haptics { Haptics.tap() }
            onEdit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(o.name): \(!o.reachable ? "no connection" : o.busy ? "switching" : !known ? "state unknown" : on ? "on" : "off")"
            + (o.reachable && !detail.isEmpty ? ", \(detail)" : ""))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if canSwitch { onToggle() } }
        .accessibilityAction(named: "Name, room, icon and timers", onEdit)
        .accessibilityIdentifier("output-" + o.name)
    }
}

/// An output as a row: icon, name and details (tap for the editor), and the on/off key.
struct OutputRow: View {
    @Environment(\.term) private var term
    let o: OutputUi
    let showRoom: Bool
    let onToggle: () -> Void
    let onEdit: (() -> Void)?

    var body: some View {
        // Unreachable: the last known state may be wrong, so it is not shown (show real state only).
        let on = o.reachable && o.status?.on == true
        let known = o.reachable && o.status != nil
        var parts = [String]()
        if showRoom && !o.room.isEmpty { parts.append(o.room) }
        if !o.reachable { parts.append("No connection") } else if let w = o.status?.watts { parts.append(formatWatts(w)) }
        if let c = o.config {
            if c.autoOff { parts.append("⏱ Auto-off \(formatDelay(c.autoOffDelay))") }
            if c.autoOn { parts.append("⏱ Auto-on \(formatDelay(c.autoOnDelay))") }
        }
        // Breaks only between the parts, never inside one.
        let details = parts.map { $0.replacingOccurrences(of: " ", with: "\u{00A0}").replacingOccurrences(of: "-", with: "\u{2011}") }
            .joined(separator: " · ")
        let iconShape = term.crt ? term.controlShape : KeyShape.round
        let label = stateLabel(o)
        return HStack(spacing: Dimens.gap) {
            OutputIconView(icon: o.icon, color: on ? term.primary : term.dim, size: 24)
                .frame(width: Dimens.iconBox, height: Dimens.iconBox)
                .background(iconShape.fill(on ? term.primary.opacity(0.16) : term.bg))
                .overlay(iconShape.strokeBorder(on ? term.primary : term.border, lineWidth: 1))
            VStack(alignment: .leading, spacing: 3) {
                Text(o.name).font(term.font(term.crt ? 20 : 17, bold: !term.crt)).foregroundColor(term.text).lineLimit(1)
                if !details.isEmpty {
                    Text(details).font(term.font(13)).foregroundColor(!o.reachable ? term.warn : term.dim).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { onEdit?() }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(onEdit == nil ? [] : .isButton)
            .accessibilityHint(onEdit == nil ? "" : "Name, room, icon and timers")
            KeyButton(description: "\(o.name): \(!known ? "state unknown" : on ? "on" : "off"). Tap to switch.", width: 84, height: Dimens.buttonHeight + 4,
                      active: on, shape: term.crt ? nil : KeyShape(radius: 26), identifier: "switch-" + o.name, onClick: onToggle) { color in
                Text(term.crt ? label.uppercased() : label).font(term.font(term.crt ? 20 : 16, bold: !term.crt)).foregroundColor(color)
                    .textGlow(color, on: on && term.crt)
            }
            .disabled(o.busy || !o.reachable)
        }
        .padding(Dimens.rowPadding)
        .pane(glowColor: on ? term.primary.opacity(0.6) : nil)
    }
}

private struct ConnectionProblem: View {
    @Environment(\.term) private var term
    let onRetry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TText("⚠ Can't reach the devices", size: 16, bold: true, color: term.warn)
            TText("Check the Wi-Fi, or the VPN when you are away. The app keeps trying every few seconds.", size: 13, color: term.dim)
                .fixedSize(horizontal: false, vertical: true)
            TButton(kind: .outlined, action: onRetry) { Text("Try now") }
        }
        .padding(Dimens.rowPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .pane(glowColor: term.warn)
    }
}

/// Name, room, icon and timers of one output (Android's bottom sheet).
/// Name, room, icon and timers of one output (Android's bottom sheet). Everything is read once, when it opens: timers
/// that arrive later keep showing "not loaded" rather than defaults that Save would write to the device.
private struct TimerSheet: View {
    @Environment(\.term) private var term
    let o: OutputUi
    let rooms: [String]
    let onDismiss: () -> Void
    let onSave: (String, String, OutputIcon, SwitchConfig?) -> Void
    private let start: SwitchConfig?

    @State private var name: String
    @State private var room: String
    @State private var icon: OutputIcon
    @State private var autoOff: Bool
    @State private var offDelay: Double
    @State private var autoOn: Bool
    @State private var onDelay: Double

    init(o: OutputUi, rooms: [String], onDismiss: @escaping () -> Void, onSave: @escaping (String, String, OutputIcon, SwitchConfig?) -> Void) {
        self.o = o; self.rooms = rooms; self.onDismiss = onDismiss; self.onSave = onSave
        start = o.config
        _name = State(initialValue: o.name)
        _room = State(initialValue: o.room)
        _icon = State(initialValue: o.icon)
        _autoOff = State(initialValue: o.config?.autoOff ?? false)
        _offDelay = State(initialValue: o.config?.autoOffDelay ?? 420)
        _autoOn = State(initialValue: o.config?.autoOn ?? false)
        _onDelay = State(initialValue: o.config?.autoOnDelay ?? 60)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.55).ignoresSafeArea().onTapGesture(perform: onDismiss)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    TField(label: "Name", text: $name)
                    TText("\(o.device.app) · channel \(o.channel + 1) of \(o.device.channels)", size: 12, color: term.dim)
                    RoomPicker(room: $room, rooms: rooms)
                    IconPicker(icon: $icon)
                    Divider().background(term.border)
                    if start == nil {
                        TText("Timers not loaded yet (device not reachable).", color: term.dim)
                    } else {
                        TimerBlock(title: "Auto-off", explanation: "Turns off this long after it was switched on", enabled: $autoOff, delay: $offDelay)
                        Divider().background(term.border)
                        TimerBlock(title: "Auto-on", explanation: "Turns on this long after it was switched off", enabled: $autoOn, delay: $onDelay)
                        TText("Saved on the device: works without this app and without internet.", size: 12, color: term.dim)
                    }
                    HStack(spacing: Dimens.gap) {
                        TButton(kind: .outlined, action: onDismiss) { Text("Cancel").frame(maxWidth: .infinity, minHeight: 44) }
                        TButton(action: {
                            var config = start
                            config?.autoOff = autoOff; config?.autoOffDelay = offDelay; config?.autoOn = autoOn; config?.autoOnDelay = onDelay
                            onSave(name, room, icon, config)
                        }) { Text(start == nil ? "Save name" : "Save").frame(maxWidth: .infinity, minHeight: 44) }
                            .accessibilityIdentifier("save-output")
                    }
                }
                .padding(20).padding(.bottom, 20)
            }
            .frame(maxHeight: 640)
            .background(KeyShape(radius: term.crt ? 0 : 24).fill(term.surface).ignoresSafeArea())
            .overlay(KeyShape(radius: term.crt ? 0 : 24).strokeBorder(term.paneBorder, lineWidth: term.borderWidth).ignoresSafeArea())
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape, onDismiss)
        }
    }
}

private struct TimerBlock: View {
    @Environment(\.term) private var term
    let title: String
    let explanation: String
    @Binding var enabled: Bool
    @Binding var delay: Double
    @State private var custom: Bool
    @State private var minutes = ""

    init(title: String, explanation: String, enabled: Binding<Bool>, delay: Binding<Double>) {
        self.title = title; self.explanation = explanation; _enabled = enabled; _delay = delay
        _custom = State(initialValue: !delayPresets.contains(delay.wrappedValue))
        let m = delay.wrappedValue / 60
        _minutes = State(initialValue: m == m.rounded() ? String(Int(m)) : String(format: "%.1f", m))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TToggle(title: title, subtitle: explanation, on: $enabled)
            if enabled {
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(delayPresets, id: \.self) { preset in
                        FilterChipView(label: formatDelay(preset), selected: !custom && preset == delay) { custom = false; delay = preset }
                    }
                    FilterChipView(label: "Custom", selected: custom) {
                        custom = true
                        let m = delay / 60
                        minutes = m == m.rounded() ? String(Int(m)) : String(format: "%.1f", m)
                    }
                }
                if custom {
                    TField(label: "Minutes", text: Binding(get: { minutes }, set: { text in
                        minutes = text
                        if let v = Double(text.replacingOccurrences(of: ",", with: ".")), v > 0, v <= 24 * 60 { delay = (v * 60).rounded() }
                    }), keyboard: .decimalPad)
                    TText("Now: \(formatDelay(delay))", size: 12, color: term.dim)
                }
            }
        }
    }
}

/// Pick a room already used by another output, "No room", or type a new one.
private struct RoomPicker: View {
    @Environment(\.term) private var term
    @Binding var room: String
    let rooms: [String]
    @State private var typing: Bool

    init(room: Binding<String>, rooms: [String]) {
        _room = room
        self.rooms = rooms
        let r = room.wrappedValue.trimmingCharacters(in: .whitespaces)
        _typing = State(initialValue: !r.isEmpty && !rooms.contains { $0.lowercased() == r.lowercased() })
    }

    var body: some View {
        let trimmed = room.trimmingCharacters(in: .whitespaces)
        let known = rooms.contains { $0.lowercased() == trimmed.lowercased() }
        VStack(alignment: .leading, spacing: 8) {
            TText("Room", size: 16, bold: true)
            FlowLayout(spacing: 8, lineSpacing: 8) {
                ForEach(rooms, id: \.self) { r in
                    FilterChipView(label: r, selected: !typing && r.lowercased() == trimmed.lowercased()) { typing = false; room = r }
                }
                FilterChipView(label: "No room", selected: !typing && trimmed.isEmpty) { typing = false; room = "" }
                FilterChipView(label: "New room…", selected: typing) { typing = true; if known { room = "" } }
            }
            if typing { TField(label: "New room", text: $room) }
        }
    }
}

private struct IconPicker: View {
    @Binding var icon: OutputIcon
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TText("Icon", size: 16, bold: true)
            FlowLayout(spacing: 8, lineSpacing: 8) {
                ForEach(OutputIcon.allCases, id: \.self) { i in
                    FilterChipView(label: i.label, selected: i == icon, icon: i) { icon = i }
                }
            }
        }
    }
}

/// Arrange mode: drag handles for the rooms and for the outputs (within their room, or in the flat list).
private struct ArrangeContent: View {
    @EnvironmentObject private var vm: HomeModel
    @Environment(\.term) private var term

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if vm.switchView == .rooms {
                let groups = vm.roomGroups
                let named = groups.filter { $0.room != nil }
                if named.count > 1 {
                    heading("Rooms")
                    ReorderableList(items: named, keyOf: { "room/\($0.room ?? "")" }, nameOf: { $0.room ?? "" }, onMove: vm.moveRoom) { g in
                        TText(g.room ?? "", size: 16, bold: true).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                ForEach(groups, id: \.room) { g in
                    heading(g.room ?? "Other")
                    ReorderableList(items: g.items, keyOf: { $0.key }, nameOf: { $0.name }, onMove: { vm.moveInRoom(g.room, $0, $1) }) { o in row(o) }
                }
            } else {
                ReorderableList(items: vm.outputs, keyOf: { $0.key }, nameOf: { $0.name }, onMove: vm.moveInAll) { o in row(o) }
            }
            TText("Drag the handle to move. Tap Done when finished.", size: 12, color: term.dim).padding(4)
        }
    }

    private func heading(_ text: String) -> some View {
        TText(text, size: 13, bold: true, color: term.dim).padding(.leading, 4).padding(.top, 12).accessibilityAddTraits(.isHeader)
    }

    private func row(_ o: OutputUi) -> some View {
        HStack(spacing: Dimens.gap) {
            OutputIconView(icon: o.icon, color: term.dim, size: 22)
            TText(o.name, size: 16).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
