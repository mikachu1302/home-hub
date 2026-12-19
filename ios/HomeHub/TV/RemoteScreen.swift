import SwiftUI
import HomeHubCore

/// The pages of the big area under the app row, in swipe order.
enum PadPage: Int, CaseIterable {
    case pad, numbers, more

    var label: String {
        switch self {
        case .pad: return "Pad"
        case .numbers: return "Numbers"
        case .more: return "More keys"
        }
    }
}

/// tv-remote's remote, the Android TV page's content. Home Hub: no settings key in the header (Settings > Android TV);
/// the small back key where it was.
struct RemoteScreen: View {
    let tv: PairedTv
    var onAddApp: () -> Void
    /// Home Hub: the key at the bottom that switches straight to the TV page.
    var onSwitchToTv: () -> Void

    @EnvironmentObject private var vm: RemoteViewModel
    @Environment(\.term) private var term
    @StateObject private var pageDrag = PageDragState()
    @State private var page = Demo.enabled ? min(max(Demo.tvPage, 0), 2) : 0
    /// Keyboard bar: nil = closed, otherwise the id of the session (a new id resets the field).
    @State private var keyboard: Int? = Demo.enabled && Demo.tvScreen == "keyboard" ? 1 : nil
    @State private var keyboardInitial = ""
    @State private var sessions = 0

    private var on: Bool { vm.tvState.on == true }

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 10) {
                if term.crt {
                    CrtHeader(tv: tv, on: on)
                } else {
                    GlassHeader(tv: tv, on: on)
                }
                AppRow(onAddApp: onAddApp)
                SwipePager(count: PadPage.allCases.count, page: $page) { i in PageContent(entry: PadPage(rawValue: i) ?? .pad) }
                PagerDots(count: PadPage.allCases.count, page: $page, flagColours: false) { PadPage(rawValue: $0)?.label ?? "" }
                BottomControls(keyboardOpen: keyboard != nil, onKeyboard: toggleKeyboard, onSwitchToTv: onSwitchToTv)
                    .environment(\.swipeable, true)
            }
            // Extra room below: the home-gesture area reaches higher than the system bar's own inset.
            .padding(.init(top: 6, leading: 16, bottom: 12, trailing: 16))
            .ignoresSafeArea(.keyboard)

            if let id = keyboard {
                KeyboardBar(initial: keyboardInitial, label: vm.tvState.textField?.label ?? "", onClose: { keyboard = nil })
                    .id(id)
            }
        }
        .environmentObject(pageDrag)
        // Back closes the keyboard first (Android: its BackHandler).
        .backHandler(enabled: keyboard != nil) { keyboard = nil }
        // The TV asked for the keyboard (a text field got focus): open ours with that field's text.
        .onChange(of: vm.tvState.keyboardRequests) { count in
            if count > 0 { openKeyboard(vm.tvState.textField?.value ?? "") }
        }
    }

    private func openKeyboard(_ initial: String) {
        keyboardInitial = initial
        sessions += 1
        keyboard = sessions
    }

    private func toggleKeyboard() {
        if keyboard == nil { openKeyboard("") } else { keyboard = nil }
    }
}

// MARK: - status

/// A status chip; with `glyph` (Home Hub) the glass style shows only that icon, `text` is what VoiceOver says. The TV
/// page's header uses the same chips (TvScreen.swift).
struct Chip: Identifiable {
    let id = UUID()
    let text: String
    let color: Color
    var dot = true
    var glyph: String?
}

private func statusChips(link: Link, state: TvState, voice: VoiceUi, term: TermTheme) -> [Chip] {
    var chips = [Chip]()
    switch voice {
    case .listening: chips.append(Chip(text: "listening…", color: term.action))
    case .starting: chips.append(Chip(text: "starting voice…", color: term.dim))
    case .unavailable: chips.append(Chip(text: "voice not available right now", color: term.warn))
    case .idle: break
    }
    switch link {
    // Home Hub: no "tv on/off" chip, so the open app fits in the same row; the power key glows while the stick is on.
    case .connected: chips.append(Chip(text: "connected", color: term.primary, glyph: "link"))
    // Connecting says so in words: the same link icon in another colour would rely on colour alone.
    case .connecting: chips.append(Chip(text: "connecting…", color: term.dim))
    case .retrying: chips.append(Chip(text: "can't reach the TV, retrying (tap to retry now)", color: term.warn, glyph: "link-off"))
    case .pinChanged: chips.append(Chip(text: "certificate changed, pair again", color: term.warn))
    case .pairAgain: chips.append(Chip(text: "the stick doesn't know this phone, pair again (Settings > Android TV)", color: term.warn))
    case .idle: chips.append(Chip(text: "not connected", color: term.dim, glyph: "link-off"))
    }
    // The stick keeps reporting the last app after it went off: only an app on a stick that is on is "open".
    if let pkg = state.appPackage, state.on != false {
        chips.append(Chip(text: shortcutForPackage(pkg, label: state.appLabel).name, color: term.action, dot: false))
    }
    return chips
}

/// The status line of the CRT style: chips as upper-case text separated by dots.
func statusLine(_ chips: [Chip], separator: Color, font: Font) -> Text {
    var text = Text("")
    for (index, chip) in chips.enumerated() {
        if index > 0 { text = text + Text("  ·  ").foregroundColor(separator) }
        text = text + Text(chip.text.uppercased()).foregroundColor(chip.color)
    }
    return text.font(font)
}

struct StatusChipView: View {
    @Environment(\.term) private var term
    let chip: Chip

    var body: some View {
        if let glyph = chip.glyph {
            // Home Hub: the connection as an icon in a small round badge; the words stay for VoiceOver.
            Glyph(name: glyph, color: chip.color, size: 13, strokeWidth: 2.4)
                .frame(width: 22, height: 22)
                .background(term.cornered(.round).fill(chip.color.opacity(0.12)))
                .overlay(term.cornered(.round).strokeBorder(chip.color.opacity(0.5), lineWidth: 1))
                .accessibilityElement()
                .accessibilityLabel(chip.text)
        } else {
            StatusChip(text: chip.text, color: chip.color, dot: chip.dot)
        }
    }
}

// MARK: - headers

private struct CrtHeader: View {
    @EnvironmentObject private var vm: RemoteViewModel
    @Environment(\.term) private var term
    @Environment(\.backAction) private var back
    let tv: PairedTv
    let on: Bool

    var body: some View {
        let chips = statusChips(link: vm.link, state: vm.tvState, voice: vm.voice, term: term)
        HStack(alignment: .top, spacing: 12) {
            if let back { BackKeyView(onBack: back) }
            VStack(alignment: .leading, spacing: 0) {
                TvSwitcher(active: tv)
                statusLine(chips, separator: term.dim, font: term.font(14)).lineSpacing(0).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { vm.retry() }
            RemoteButton(powerLabel(vm.tvState), key: Key.power, width: 52, height: 52, active: on) { color in
                Text("PWR").font(term.font(13)).foregroundColor(color).textGlow(color, on: on)
            }
        }
    }
}

private struct GlassHeader: View {
    @EnvironmentObject private var vm: RemoteViewModel
    @Environment(\.term) private var term
    @Environment(\.backAction) private var back
    let tv: PairedTv
    let on: Bool

    var body: some View {
        let chips = statusChips(link: vm.link, state: vm.tvState, voice: vm.voice, term: term)
        HStack(spacing: 12) {
            if let back { BackKeyView(onBack: back) }
            VStack(alignment: .leading, spacing: 6) {
                TvSwitcher(active: tv)
                // Home Hub: one line that never wraps; chips shrink to the space left and end in "…".
                HStack(spacing: 6) { ForEach(chips) { StatusChipView(chip: $0) } }.lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { vm.retry() }
            RemoteButton(powerLabel(vm.tvState), key: Key.power, width: 46, height: 46, active: on, shape: .round) { color in
                Glyph(name: "power", color: color, size: 22)
            }
        }
        .padding(12)
        .pane(KeyShape(radius: 20))
    }
}

private func powerLabel(_ state: TvState) -> String {
    "Power, " + (state.on.map { $0 ? "on" : "off" } ?? "state unknown")
}

/// The TV's name; tap it to switch to another paired TV or add one.
private struct TvSwitcher: View {
    @EnvironmentObject private var vm: RemoteViewModel
    @Environment(\.term) private var term
    let active: PairedTv

    var body: some View {
        let nameColor = term.crt ? term.primary : term.text
        Menu {
            ForEach(vm.tvs, id: \.name) { tv in
                Button { vm.selectTv(tv) } label: {
                    if tv == active { Label(tv.name, systemImage: "checkmark") } else { Text(tv.name) }
                }
            }
            Button("Add a TV…") { vm.beginAddTv() }
        } label: {
            HStack(spacing: 4) {
                Text(term.crt ? "> \(active.name)" : active.name)
                    .font(term.font(15, bold: true))
                    .foregroundColor(nameColor)
                    .textGlow(nameColor, on: term.crt)
                    .lineLimit(1)
                Glyph(name: "down", color: nameColor, size: 16, strokeWidth: 2.6)
            }
        }
        .accessibilityLabel("TV: \(active.name). Switch TV")
    }
}

// MARK: - app row

struct AppRow: View {
    @EnvironmentObject private var vm: RemoteViewModel
    @Environment(\.term) private var term
    let onAddApp: () -> Void

    private var current: AppShortcut? {
        // The stick keeps reporting the last app after it went off: only an app on a stick that is on is "open".
        guard vm.tvState.on != false, let pkg = vm.tvState.appPackage else { return nil }
        return shortcutForPackage(pkg, label: vm.tvState.appLabel)
    }

    var body: some View {
        let size: CGFloat = term.crt ? 58 : 56
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: term.crt ? 8 : 10) {
                ForEach(vm.apps, id: \.self) { app in
                    Button {
                        if vm.settings.haptics { Haptics.tap() }
                        vm.launch(app.link)
                    } label: {
                        VStack(spacing: 4) {
                            AppTile(name: app.name, size: size, current: current?.link == app.link)
                            label(term.crt ? app.name.uppercased() : app.name)
                        }
                        .frame(width: 66)
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open \(app.name) on the TV")
                    .accessibilityIdentifier("app-" + app.name)
                }
                Button(action: onAddApp) {
                    VStack(spacing: 4) {
                        Glyph(name: "plus", color: term.primary, size: 26, strokeWidth: 2.4)
                            .frame(width: size, height: size)
                            .pane(term.crt ? .square : KeyShape(radius: size * 0.3))
                        label(term.crt ? "ADD" : "Add")
                    }
                    .frame(width: 66)
                    .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add an app shortcut")
                .accessibilityIdentifier("app-add")
            }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(term.font(11)).foregroundColor(term.dim).lineLimit(1).frame(width: 66)
    }
}

// MARK: - the pager

/// The big area: the D-pad, the number pad and the more keys, swiped sideways. A touch that starts on a key and
/// turns into a swipe sends nothing (see `RemoteButton`).
private struct PageContent: View {
    @Environment(\.term) private var term
    let entry: PadPage

    var body: some View {
        switch entry {
        case .pad: TvDirectionPad()
        case .numbers: Keypad()
        case .more: MoreKeysPage()
        }
    }
}

// MARK: - pads

/// The D-pad with the TV's keys (tv-remote's CRT cross and glass dial); arrows hold or repeat while held.
struct TvDirectionPad: View {
    @Environment(\.term) private var term

    var body: some View {
        DirectionPad { direction, size in
            RemoteButton(direction.rawValue.capitalizedFirst, key: keyCode(direction), width: size, height: size, repeats: true, ghost: !term.crt,
                         shape: term.crt ? nil : .round) { color in
                if term.crt { Solid(name: "tri-" + direction.rawValue, color: color, size: size * 0.33) } else {
                    Glyph(name: direction.rawValue, color: color, size: 32, strokeWidth: 2.4)
                }
            }
        } ok: { size in
            RemoteButton("OK", key: Key.center, width: size, height: size, hold: true, look: .action, strong: true, shape: term.crt ? nil : .round) { color in
                CrtText("OK", size: term.crt ? 26 : 22, color: color, bold: true, glow: term.crt)
            }
        }
    }

    private func keyCode(_ d: PadDirection) -> Int {
        switch d {
        case .up: return Key.up
        case .down: return Key.down
        case .left: return Key.left
        case .right: return Key.right
        }
    }
}

/// Text in the style's font and a colour, optionally glowing (the CRT look).
struct CrtText: View {
    @Environment(\.term) private var term
    let text: String
    var size: CGFloat
    var color: Color
    var bold = false
    var glow = false

    init(_ text: String, size: CGFloat, color: Color, bold: Bool = false, glow: Bool = false) {
        self.text = text; self.size = size; self.color = color; self.bold = bold; self.glow = glow
    }

    var body: some View {
        Text(text).font(term.font(size, bold: bold)).foregroundColor(color).textGlow(color, on: glow).lineLimit(1)
    }
}

struct Keypad: View {
    @Environment(\.term) private var term

    var body: some View {
        let gap: CGFloat = term.crt ? 6 : 8
        // Rows share the height of the page (at most 4 x 64 pt), so the pad fits whatever room there is.
        VStack(spacing: gap) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: gap) {
                    ForEach(0..<3, id: \.self) { col in
                        let n = row * 3 + col + 1
                        RemoteButton("Digit \(n)", key: Key.digit0 + n) { CrtText("\(n)", size: 24, color: $0) }
                    }
                }
            }
            HStack(spacing: gap) {
                RemoteButton("TV input", key: Key.tv, look: .primary) { CrtText("TV", size: 20, color: $0) }
                RemoteButton("Digit 0", key: Key.digit0) { CrtText("0", size: 24, color: $0) }
                RemoteButton("Menu", key: Key.menu, look: .primary) { CrtText("MENU", size: 18, color: $0) }
            }
        }
        .frame(maxHeight: 280)
    }
}

struct MoreKeysPage: View {
    @Environment(\.term) private var term

    var body: some View {
        let gap: CGFloat = term.crt ? 6 : 8
        VStack(spacing: gap) {
            ForEach(Array(moreKeys.enumerated()), id: \.offset) { _, row in
                HStack(spacing: gap) {
                    ForEach(row, id: \.label) { key in
                        RemoteButton(key.description, key: key.code, repeats: key.repeats) { color in
                            if let glyph = key.glyph {
                                Solid(name: glyph, color: color, size: 24)
                            } else if let bar = key.color {
                                RoundedRectangle(cornerRadius: 3).fill(Color(hex: bar)).frame(width: 30, height: 12)
                            } else {
                                CrtText(key.label, size: 13, color: color)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxHeight: 290)
    }
}

// MARK: - bottom controls

struct BottomControls: View {
    @EnvironmentObject private var vm: RemoteViewModel
    @EnvironmentObject private var hisense: TvViewModel
    @Environment(\.term) private var term
    let keyboardOpen: Bool
    let onKeyboard: () -> Void
    let onSwitchToTv: () -> Void

    var body: some View {
        let volume = shownVolume(vm, hisense)
        let muted = volume?.muted == true
        HStack(spacing: 8) {
            Rocker(title: volume == nil ? "VOL" : (muted ? "MUTED" : "VOL \(volume!.level)"),
                   upLabel: "Volume up", upKey: Key.volumeUp, downLabel: "Volume down", downKey: Key.volumeDown)
            VStack(spacing: term.crt ? 6 : 8) {
                HStack(spacing: 6) {
                    // The same places as on the TV page: Home, Menu, Back; below them Keyboard, Mic, Mute.
                    ClusterKey(label: "HOME", description: "Home", glyph: "home", key: Key.home)
                    ClusterKey(label: "MENU", description: "Menu", glyph: "menu", key: Key.menu)
                    ClusterKey(label: "BACK", description: "Back", glyph: "back", key: Key.back)
                }
                HStack(spacing: 6) {
                    ClusterKey(label: "KBD", description: "Keyboard", glyph: "kbd", key: nil, active: keyboardOpen, onClick: onKeyboard)
                    ClusterKey(label: "MIC", description: "Voice search, hold to talk", glyph: "mic", key: nil,
                               active: vm.voice == .listening, activeColor: term.action,
                               onDown: { vm.startVoice() }, onUp: { vm.stopVoice() })
                    ClusterKey(label: "MUTE", description: "Mute, " + (muted ? "on" : "off"), glyph: muted ? "speaker-off" : "speaker",
                               key: Key.volumeMute, active: muted, activeColor: term.action)
                }
                // Home Hub: the TV page has the key back to here in the same place.
                OneTwoRow { width in
                    PageSwitchKey(text: "TV", description: "Switch to the TV page", identifier: "switch-tv", width: width, onClick: onSwitchToTv)
                } right: { width in
                    playPause(width)
                }
            }
            Rocker(title: "CH", upLabel: "Channel up", upKey: Key.channelUp, downLabel: "Channel down", downKey: Key.channelDown)
        }
        .frame(height: term.key(term.crt ? 184 : 188))
    }
}

extension BottomControls {
    fileprivate func playPause(_ width: CGFloat) -> some View {
        RemoteButton("Play or pause", key: Key.playPause, width: width, height: term.key(56), look: .primary, shape: term.square ? nil : KeyShape(radius: 28)) { color in
            if term.crt { CrtText("PLAY/PAUSE", size: 15, color: color, glow: true) } else { Glyph(name: "play", color: color, size: 26) }
        }
    }
}

/// A key of the 3 x 3 cluster: a text label in the CRT style, an icon in the glass style.
struct ClusterKey: View {
    @Environment(\.term) private var term
    let label: String
    let description: String
    let glyph: String
    let key: Int?
    var active = false
    var activeColor: Color?
    var onClick: (() -> Void)?
    var onDown: (() -> Void)?
    var onUp: (() -> Void)?

    var body: some View {
        if term.crt {
            RemoteButton(description, key: key, height: term.key(56), active: active, activeColor: activeColor, onClick: onClick, onDown: onDown, onUp: onUp) { color in
                CrtText(label, size: 13, color: color, glow: active)
            }
        } else {
            RemoteButton(description, key: key, active: active, activeColor: activeColor, shape: .round, onClick: onClick, onDown: onDown, onUp: onUp) { color in
                Glyph(name: glyph, color: color, size: 24)
            }
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: 56, maxHeight: 56)
            .frame(maxWidth: .infinity)
        }
    }
}

struct Rocker: View {
    @Environment(\.term) private var term
    let title: String
    let upLabel: String
    let upKey: Int
    let downLabel: String
    let downKey: Int

    var body: some View {
        RockerFrame(title: title, width: 72, height: term.key(term.crt ? 184 : 188)) { top, _, _ in
            RemoteButton(top ? upLabel : downLabel, key: top ? upKey : downKey, width: term.crt ? nil : 58, height: term.crt ? term.key(66) : 58,
                         repeats: true, look: .primary, shape: term.square ? nil : .round) { color in
                CrtText(top ? "+" : "−", size: term.crt ? 30 : 24, color: color, bold: true, glow: term.crt)
            }
        }
    }
}

// MARK: - keyboard

/// An invisible character that is always in the field, so backspace has something to delete.
private let sentinel = "\u{200B}"

/// Typing here is mirrored on the TV's focused text field, character by character. Docked above the phone's keyboard
/// so the remote stays usable.
private struct KeyboardBar: View {
    @EnvironmentObject private var vm: RemoteViewModel
    @Environment(\.term) private var term
    let initial: String
    let label: String
    let onClose: () -> Void

    /// What we believe the TV's field holds. The field shows `sentinel` + mirror.
    @State private var mirror = ""
    @State private var text = sentinel
    @FocusState private var focused: Bool

    var body: some View {
        let shape = term.square ? KeyShape.square : KeyShape(radius: 20)
        HStack(spacing: 8) {
            TextField(label.isEmpty ? "Type on the TV" : label, text: $text)
                .font(term.font(16))
                .foregroundColor(term.text)
                .tint(term.primary)
                .focused($focused)
                .autocorrectionDisabled(true)
                .textInputAutocapitalization(.never)
                .submitLabel(.send)
                .onSubmit {
                    vm.press(Key.enter)
                    onClose()
                }
                .padding(.horizontal, 12)
                .frame(height: 44)
                .background(term.controlShape.fill(term.bg))
                .overlay(term.controlShape.strokeBorder(term.border, lineWidth: 1))
                .accessibilityIdentifier("keyboard-field")
            TButton(kind: .text, action: onClose) { Text("Close") }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(shape.fill(term.surface))
        .overlay(shape.strokeBorder(term.crt ? term.primary : term.primary.opacity(0.4), lineWidth: term.borderWidth))
        .onAppear {
            mirror = initial
            text = sentinel + initial
            focused = true
        }
        .onChange(of: text) { raw in
            let content = raw.hasPrefix(sentinel) ? String(raw.dropFirst()) : raw
            if raw.isEmpty && mirror.isEmpty {
                // Backspace over the sentinel with nothing typed: delete on the TV.
                vm.press(Key.del)
                text = sentinel
            } else if content != mirror {
                vm.typed(old: mirror, new: content)
                mirror = content
                if !raw.hasPrefix(sentinel) { text = sentinel + content }
            }
        }
    }
}
