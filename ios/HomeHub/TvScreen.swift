import SwiftUI
import HomeHubCore

/// What the TV page needs from outside: the TV chosen in Settings > TV, Wake-on-LAN (tv-remote's), messages, Settings.
struct TvPageLinks {
    /// A TV is chosen in Settings > TV (its address is where the remote connects to).
    let tvChosen: Bool
    /// Sends Wake-on-LAN; false when no MAC address is set.
    let wake: () -> Bool
    let message: (String) -> Void
    let openSettings: () -> Void
    /// The key at the bottom that switches straight to the Android TV page.
    let openAndroidTv: () -> Void
}

/// The TV page (Android's ui/TvScreen.kt): the Hisense TV over its own remote protocol (docs/PROTOCOLS.md), laid out
/// like the Android TV page (docs/DESIGN.md). Until the TV is chosen, the certificate imported and the phone paired,
/// it says what is missing; pairing runs here. Connected while the page is visible and the app in front.
struct TvScreen: View {
    @EnvironmentObject private var vm: TvViewModel
    let title: String
    let links: TvPageLinks

    var body: some View {
        Group { content }
            .modifier(ConnectTvWhileVisible())
            // Back cancels pairing before it leaves the page (Android: its BackHandler).
            .backHandler(enabled: vm.pairingUi != .none) { vm.cancelPairing() }
    }

    private func wake() {
        links.message(links.wake() ? "Wake signal sent (works when the TV is fully in standby)" : "Set the TV's MAC address in Settings > TV")
    }

    @ViewBuilder private var content: some View {
        if vm.pairingUi != .none {
            TvPairingScreen(title: title, state: vm.pairingUi)
        } else if !links.tvChosen {
            TvSetupScreen(title: title, status: "TV not set up yet") {
                SetupText(text: "Choose the TV in Settings > TV first.")
                settingsButton
            }
        } else if vm.certificate == nil {
            TvSetupScreen(title: title, status: "Certificate missing") {
                SetupText(text: "Import the TV's certificate in Settings > TV.")
                settingsButton
            }
        } else if !vm.paired || vm.link == .pairAgain || vm.link == .certificateChanged {
            TvSetupScreen(title: title, status: pairStatus) {
                SetupText(text: "The TV must be on. It shows a 4-digit PIN for a few seconds.")
                TButton(action: { vm.startPairing() }) { Text(vm.paired ? "Pair again" : "Pair with the TV").frame(maxWidth: .infinity, minHeight: 48) }
                    .accessibilityIdentifier("tv-pair")
                TButton(kind: .outlined, action: wake) { Text("Wake the TV (Wake-on-LAN)").frame(maxWidth: .infinity, minHeight: 44) }
            }
        } else {
            TvRemote(title: title, wake: wake, message: links.message, openAndroidTv: links.openAndroidTv)
        }
    }

    private var pairStatus: String {
        if !vm.paired { return "Not paired yet" }
        return vm.link == .certificateChanged ? "TV certificate changed, pair again" : "Pairing ran out, pair again"
    }

    private var settingsButton: some View {
        TButton(action: links.openSettings) { Text("Open Settings > TV").frame(maxWidth: .infinity, minHeight: 48) }
            .accessibilityIdentifier("tv-open-settings")
    }
}

/// Connected while a page with the TV's keys is shown, `enabled` and the app is in front; closed when any of them ends.
struct ConnectTvWhileVisible: ViewModifier {
    @EnvironmentObject private var vm: TvViewModel
    @Environment(\.scenePhase) private var phase
    var enabled = true
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { if enabled { vm.pageShown(id, appActive: phase == .active) } }
            .onDisappear { vm.pageHidden(id) }
            .onChange(of: enabled) { on in
                if on { vm.pageShown(id, appActive: phase == .active) } else { vm.pageHidden(id) }
            }
            .onChange(of: phase) { p in
                guard enabled else { return }
                if p == .active { vm.onForeground() } else if p == .background { vm.onBackground() }
            }
    }
}

/// The connection in a few words and its colour (never colour alone: the words differ).
func tvStatus(_ link: TvLink, _ state: VidaaTvState, _ term: TermTheme) -> (String, Color) {
    switch link {
    case .connected:
        if state.on == false { return ("Connected · TV in standby", term.dim) }
        if let showing = state.showing { return ("Connected · \(showing)", term.primary) }
        return ("Connected", term.primary)
    case .connecting: return ("Connecting…", term.dim)
    case .retrying: return ("Can't reach the TV (off?), retrying", term.warn)
    case .pairAgain: return ("Pairing ran out, pair again on the TV page", term.warn)
    case .certificateChanged: return ("TV certificate changed, pair again on the TV page", term.warn)
    case .idle: return ("Not connected", term.dim)
    }
}

private func powerDescription(_ state: VidaaTvState) -> String {
    "Power, " + (state.on.map { $0 ? "on" : "standby" } ?? "state unknown")
}

private func muteDescription(_ state: VidaaTvState) -> String {
    "Mute, " + (state.muted.map { $0 ? "on" : "off" } ?? "state unknown")
}

/// The level the TV reports ("VOL 46", "MUTED"), plain "VOL" until it does.
private func volumeTitle(_ state: VidaaTvState) -> String {
    if state.muted == true { return "MUTED" }
    return state.volume.map { "VOL \($0)" } ?? "VOL"
}

// MARK: - the remote

/// The pages of the big area, in swipe order.
private enum TvPad: Int, CaseIterable {
    case pad, inputs

    var label: String { self == .pad ? "Pad" : "Inputs" }
}

private struct TvRemote: View {
    @EnvironmentObject private var vm: TvViewModel
    @Environment(\.term) private var term
    @StateObject private var pageDrag = PageDragState()
    @State private var page = Demo.enabled ? min(max(Demo.hisensePage, 0), 1) : 0
    let title: String
    let wake: () -> Void
    let message: (String) -> Void
    let openAndroidTv: () -> Void

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 12) {
                TvHeader(title: title) { powerKey }
                // Swipe sideways: the D-pad, then the TV's inputs by name.
                SwipePager(count: TvPad.allCases.count, page: $page) { i in
                    if TvPad(rawValue: i) == .inputs { TvInputs() } else { VidaaDirectionPad() }
                }
                PagerDots(count: TvPad.allCases.count, page: $page, flagColours: false) { TvPad(rawValue: $0)?.label ?? "" }
                // A touch that starts a home swipe from the bottom edge must not press a key.
                TvBottomRow(wake: wake, openAndroidTv: openAndroidTv, switchWidth: switchWidth(proxy.size.width)).environment(\.swipeable, true)
            }
            .padding(.init(top: Dimens.topPadding, leading: 16, bottom: 24, trailing: 16))
        }
        .environmentObject(pageDrag)
    }

    /// As wide as the "TV" key on the Android TV page, whose cluster sits between two rockers (the user's call): the
    /// page less its padding, the two rockers (72 pt each on iOS, `Rocker`), the two gaps beside them and the gap in
    /// the row, a third of that.
    private func switchWidth(_ page: CGFloat) -> CGFloat {
        max(40, (page - 32 - 72 * 2 - 16 - 6) / 3)
    }

    /// Power needs the connection; without it the only thing that can switch the TV on is Wake-on-LAN.
    private var powerKey: some View {
        let on = vm.state.on == true
        let size = headerKeySize(term)
        return KeyButton(description: powerDescription(vm.state), width: size, height: size, active: on, shape: term.square ? nil : .round,
                         identifier: "tv-" + VidaaKey.power.code, onPress: { _ in pressPower() }) { color in
            if term.crt { CrtText("PWR", size: 13, color: color, glow: on) } else { Glyph(name: "power", color: color, size: 22) }
        }
    }

    private func pressPower() {
        if vm.press(.power) { return }
        message("TV not connected. Trying Wake-on-LAN instead.")
        wake()
    }
}

/// The TV page's header, like the Android TV page's (docs/DESIGN.md): in glass the connection is the link icon in a
/// small badge (the words are for VoiceOver; "connecting…" stays text), then a chip with what is on screen or
/// "standby"; CRT keeps a text line. Tapping the status retries.
private struct TvHeader<Power: View>: View {
    @EnvironmentObject private var vm: TvViewModel
    @Environment(\.term) private var term
    @Environment(\.backAction) private var back
    let title: String
    @ViewBuilder let power: () -> Power

    private var chips: [Chip] {
        var chips = [Chip]()
        switch vm.link {
        case .connected: chips.append(Chip(text: "connected", color: term.primary, glyph: "link"))
        // Connecting says so in words: the same link icon in another colour would rely on colour alone.
        case .connecting: chips.append(Chip(text: "connecting…", color: term.dim))
        case .retrying: chips.append(Chip(text: "can't reach the TV, retrying (tap to retry now)", color: term.warn, glyph: "link-off"))
        default: chips.append(Chip(text: "not connected", color: term.dim, glyph: "link-off"))
        }
        if vm.link == .connected {
            if vm.state.on == false {
                chips.append(Chip(text: "standby", color: term.dim, dot: false))
            } else if let showing = vm.state.showing {
                chips.append(Chip(text: showing, color: term.action, dot: false))
            }
        }
        return chips
    }

    var body: some View {
        VStack(spacing: 10) {
            if term.crt { crt } else { glass }
            FlagLine()
        }
    }

    private var crt: some View {
        HStack(alignment: .top, spacing: 12) {
            if let back { BackKeyView(onBack: back) }
            VStack(alignment: .leading, spacing: 0) {
                Text("> " + title.uppercased()).font(term.font(18)).foregroundColor(term.primary).textGlow(term.primary)
                    .lineLimit(1).accessibilityAddTraits(.isHeader)
                statusLine(chips, separator: term.dim, font: term.font(14)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { vm.retry() }
            power()
        }
    }

    private var glass: some View {
        HStack(spacing: 12) {
            if let back { BackKeyView(onBack: back) }
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(term.font(17, bold: true)).foregroundColor(term.text).lineLimit(1).accessibilityAddTraits(.isHeader)
                HStack(spacing: 6) { ForEach(chips) { StatusChipView(chip: $0) } }.lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { vm.retry() }
            power()
        }
        .padding(12)
        .pane(KeyShape(radius: 20))
    }
}

/// The bottom row: the VOL rocker with the reported level, then Home, Menu, Back; Wake, Exit, Mute; and the switch to
/// the Android TV page beside Input.
private struct TvBottomRow: View {
    @EnvironmentObject private var vm: TvViewModel
    @Environment(\.term) private var term
    let wake: () -> Void
    let openAndroidTv: () -> Void
    let switchWidth: CGFloat

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            TvRocker()
            VStack(spacing: term.crt ? 6 : 8) {
                HStack(spacing: 6) {
                    TvClusterKey(key: .home, crtText: "HOME", glyph: "home")
                    TvClusterKey(key: .menu, crtText: "MENU", glyph: "menu")
                    TvClusterKey(key: .back, crtText: "BACK", glyph: "back")
                }
                HStack(spacing: 6) {
                    wakeKey
                    TvKey(key: .exit, height: term.key(56), shape: wide, description: "Exit the menu") { smallLabel("EXIT", "Exit", $0) }
                    muteKey
                }
                // The Android TV page has the key back to here in the same place and at the same width; Input takes the
                // rest of the row.
                HStack(spacing: 6) {
                    PageSwitchKey(text: "ATV", description: "Switch to the Android TV page", identifier: "switch-android-tv", width: switchWidth,
                                  onClick: openAndroidTv)
                    inputKey
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var wide: KeyShape? { term.square ? nil : KeyShape(radius: 28) }

    private var inputKey: some View {
        TvKey(key: .input, height: term.key(56), look: .primary, shape: wide, description: "Input menu on the TV") { color in
            Text(term.crt ? "INPUT" : "Input").font(term.font(17, bold: !term.crt)).foregroundColor(color).lineLimit(1).textGlow(color, on: term.crt)
        }
    }

    private func smallLabel(_ crt: String, _ glass: String, _ color: Color) -> some View {
        Text(term.crt ? crt : glass).font(term.font(term.crt ? 13 : 15, bold: !term.crt)).foregroundColor(color).lineLimit(1)
    }

    /// Wake-on-LAN (tv-remote's "TV on"): a network packet, the one key that works while the TV is in deep standby and
    /// nothing answers.
    private var wakeKey: some View {
        KeyButton(description: "Wake the TV (Wake-on-LAN)", height: term.key(56), look: .primary, shape: wide, identifier: "tv-wake", onClick: wake) {
            smallLabel("WAKE", "Wake", $0)
        }
    }

    private var muteKey: some View {
        let muted = vm.shownState.muted == true
        return TvClusterKey(key: .mute, crtText: "MUTE", glyph: muted ? "speaker-off" : "speaker", active: muted, activeColor: term.action,
                            description: muteDescription(vm.shownState))
    }
}

/// One of the TV's keys; arrows and volume repeat while held (`repeats`).
struct TvKey<Content: View>: View {
    @EnvironmentObject private var vm: TvViewModel
    let key: VidaaKey
    var width: CGFloat?
    var height: CGFloat?
    var repeats = false
    var look: Look = .normal
    var active = false
    var activeColor: Color?
    var strong = false
    var ghost = false
    var shape: KeyShape?
    var description: String?
    /// Called when the key could not be sent (the TV is not connected).
    var onUnsent: (() -> Void)?
    @ViewBuilder var content: (Color) -> Content

    var body: some View {
        KeyButton(description: description ?? key.label, width: width, height: height, repeats: repeats, look: look, active: active,
                  activeColor: activeColor, strong: strong, ghost: ghost, shape: shape, identifier: "tv-" + key.code,
                  onPress: { _ in press() }, content: content)
    }

    private func press() {
        if !vm.press(key) { onUnsent?() }
    }
}

/// tv-remote's cluster key: a text key in the CRT style, a round icon key in the glass style.
struct TvClusterKey: View {
    @Environment(\.term) private var term
    let key: VidaaKey
    let crtText: String
    let glyph: String
    var active = false
    var activeColor: Color?
    var description: String?
    var onUnsent: (() -> Void)?

    var body: some View {
        if term.crt {
            TvKey(key: key, height: term.key(56), active: active, activeColor: activeColor, description: description, onUnsent: onUnsent) { color in
                CrtText(crtText, size: 13, color: color, glow: active)
            }
        } else {
            // As wide as Wake and Exit: one size for every key of the cluster.
            TvKey(key: key, height: term.key(56), active: active, activeColor: activeColor, shape: term.square ? nil : KeyShape(radius: 28), description: description, onUnsent: onUnsent) { color in
                Glyph(name: glyph, color: color, size: 24)
            }
        }
    }
}

/// The D-pad with the TV's keys (tv-remote's CRT cross and glass dial); arrows repeat while held.
struct VidaaDirectionPad: View {
    @Environment(\.term) private var term

    var body: some View {
        DirectionPad { direction, size in
            TvKey(key: key(direction), width: size, height: size, repeats: true, ghost: !term.crt, shape: term.crt ? nil : .round) { color in
                if term.crt { Solid(name: "tri-" + direction.rawValue, color: color, size: size * 0.33) } else {
                    Glyph(name: direction.rawValue, color: color, size: 32, strokeWidth: 2.4)
                }
            }
        } ok: { size in
            TvKey(key: .ok, width: size, height: size, look: .action, strong: true, shape: term.crt ? nil : .round) { color in
                CrtText("OK", size: term.crt ? 26 : 22, color: color, bold: true, glow: term.crt)
            }
        }
    }

    private func key(_ d: PadDirection) -> VidaaKey {
        switch d {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        }
    }
}

/// tv-remote's VOL rocker; the title is the level the TV reports.
private struct TvRocker: View {
    @EnvironmentObject private var vm: TvViewModel
    @Environment(\.term) private var term

    var body: some View {
        RockerFrame(title: volumeTitle(vm.shownState), width: 72, height: term.key(term.crt ? 184 : 188)) { top, _, _ in
            TvKey(key: top ? .volumeUp : .volumeDown, width: term.crt ? nil : 58, height: term.crt ? term.key(66) : 58, repeats: true, look: .primary,
                  shape: term.square ? nil : .round) { color in
                CrtText(top ? "+" : "−", size: term.crt ? 30 : 24, color: color, bold: true, glow: term.crt)
            }
        }
    }
}

/// The TV's inputs under the names the user gave them on the TV, two to a row; the one in use is lit once the TV
/// reports it. A key sends the TV's own id of that input.
private struct TvInputs: View {
    @EnvironmentObject private var vm: TvViewModel
    @Environment(\.term) private var term

    var body: some View {
        let sources = vm.state.sources
        if sources.isEmpty {
            let connected = vm.link == .connected
            TText(connected ? "The TV has not listed its inputs yet." : "The TV lists its inputs once it is connected.", size: 14, color: term.dim)
        } else {
            let gap: CGFloat = term.crt ? 6 : 8
            let rows = stride(from: 0, to: sources.count, by: 2).map { Array(sources[$0..<min($0 + 2, sources.count)]) }
            VStack(spacing: gap) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: gap) {
                        ForEach(row, id: \.id) { source in InputKey(source: source, inUse: source.id == vm.state.sourceId) }
                        if row.count == 1 { Color.clear.frame(maxWidth: .infinity) }
                    }
                }
            }
            .frame(maxHeight: 76 * CGFloat(rows.count))
        }
    }
}

private struct InputKey: View {
    @EnvironmentObject private var vm: TvViewModel
    @Environment(\.term) private var term
    let source: VidaaSource
    let inUse: Bool

    var body: some View {
        let plain = source.name.isEmpty ? source.id : source.name
        let named = source.label.caseInsensitiveCompare(plain) != .orderedSame
        let description = "Switch to \(source.label)" + (named ? " (\(plain))" : "") + (inUse ? ", in use" : "")
        KeyButton(description: description, active: inUse, shape: term.square ? nil : KeyShape(radius: 20), identifier: "tv-source-" + source.id,
                  onPress: { _ in vm.selectSource(source.id) }) { color in
            VStack(spacing: 2) {
                Text(term.crt ? source.label.uppercased() : source.label).font(term.font(16, bold: !term.crt)).foregroundColor(color)
                    .lineLimit(1).textGlow(color, on: term.crt && inUse)
                if named { Text(plain).font(term.font(11)).foregroundColor(term.dim).lineLimit(1) }
            }
            .padding(.horizontal, 8)
        }
    }
}

// MARK: - custom-page blocks

/// The TV's blocks on a custom page (ids `tv_ir_…` from when they went over IR; now the network, like the TV page).
struct TvBlock: View {
    @EnvironmentObject private var vm: TvViewModel
    @Environment(\.term) private var term
    let kind: BlockKind
    /// Wake-on-LAN, for a power key that could not be sent.
    let wake: () -> Bool

    var body: some View {
        let gap: CGFloat = term.crt ? 6 : 8
        switch kind {
        case .tvIrPad:
            VidaaDirectionPad().frame(height: 250)
            HStack(spacing: gap) {
                TvClusterKey(key: .home, crtText: "HOME", glyph: "home")
                TvClusterKey(key: .menu, crtText: "MENU", glyph: "menu")
                TvClusterKey(key: .back, crtText: "BACK", glyph: "back")
            }
        case .tvIrKeys:
            HStack(spacing: gap) {
                TvClusterKey(key: .power, crtText: "PWR", glyph: "power", active: vm.state.on == true, description: powerDescription(vm.state),
                             onUnsent: { _ = wake() })
                TvClusterKey(key: .input, crtText: "INPUT", glyph: "input", description: "Input menu on the TV")
                muteKey
            }
        case .tvIrVolume:
            HStack(spacing: 8) {
                volumeKey(.volumeDown, "−")
                TText(volumeTitle(vm.shownState), size: 12, color: term.dim).lineLimit(1)
                volumeKey(.volumeUp, "+")
            }
        default:
            EmptyView()
        }
    }

    private var muteKey: some View {
        let muted = vm.shownState.muted == true
        return TvClusterKey(key: .mute, crtText: "MUTE", glyph: muted ? "speaker-off" : "speaker", active: muted, activeColor: term.action)
    }

    private func volumeKey(_ key: VidaaKey, _ text: String) -> some View {
        TvKey(key: key, height: term.key(64), repeats: true, look: .primary, shape: term.square ? nil : .round) { color in
            CrtText(text, size: 30, color: color, bold: true, glow: term.crt)
        }
    }
}

// MARK: - setting up and pairing

private struct SetupText: View {
    @Environment(\.term) private var term
    let text: String
    var color: Color?
    var body: some View { Text(text).font(term.font(16)).foregroundColor(color ?? term.text).fixedSize(horizontal: false, vertical: true) }
}

/// The page frame for setting up and pairing: the usual header (with `onBack`, its back key runs that), then the content.
private struct TvSetupScreen<Content: View>: View {
    let title: String
    let status: String
    var onBack: (() -> Void)?
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let onBack {
                    PageHeader(title, status: status, leading: { BackKeyView(onBack: onBack) }, trailing: { EmptyView() })
                } else {
                    PageHeader(title, status: status)
                }
                content()
            }
            .padding(.init(top: Dimens.topPadding, leading: Dimens.screenPadding, bottom: 32, trailing: Dimens.screenPadding))
        }
    }
}

private struct TvPairingScreen: View {
    @EnvironmentObject private var vm: TvViewModel
    @Environment(\.term) private var term
    let title: String
    let state: TvPairingUi

    var body: some View {
        TvSetupScreen(title: title, status: "Pairing", onBack: { vm.cancelPairing() }) {
            switch state {
            case .starting:
                SetupText(text: "Contacting the TV…")
            case .waitingForPin(let wrong):
                SetupText(text: "Enter the PIN shown on the TV.")
                if wrong { SetupText(text: "Wrong or too late. The TV shows a new PIN.", color: term.warn) }
                PinField()
            case .finishing:
                SetupText(text: "Checking the PIN…")
            case .failed(let message):
                SetupText(text: "Pairing failed: \(message)", color: term.warn)
                TButton(action: { vm.startPairing() }) { Text("Try again").frame(maxWidth: .infinity, minHeight: 48) }
            case .none:
                EmptyView()
            }
            TButton(kind: .text, action: { vm.cancelPairing() }) { Text("Cancel") }
        }
    }
}

/// The four digits of the PIN. The TV's dialog closes after a few seconds, so the fourth digit sends it: no extra tap.
/// A new field (empty, with the keyboard up) every time the TV asks for a PIN.
private struct PinField: View {
    @EnvironmentObject private var vm: TvViewModel
    @Environment(\.term) private var term
    @State private var pin = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("PIN", text: Binding(get: { pin }, set: { typed($0) }))
            .font(term.font(22))
            .foregroundColor(term.text)
            .tint(term.primary)
            .keyboardType(.numberPad)
            .focused($focused)
            .padding(.horizontal, 14)
            .frame(height: 52)
            .overlay(term.controlShape.strokeBorder(term.border, lineWidth: 1))
            .accessibilityLabel("PIN")
            .accessibilityIdentifier("tv-pin")
            // Not in onAppear: the keyboard does not always come up from there.
            .task { focused = true }
    }

    private func typed(_ text: String) {
        let digits = String(text.filter { $0.isASCII && $0.isNumber }.prefix(4))
        let complete = digits.count == 4 && digits != pin
        pin = digits
        if complete { vm.submitPin(digits) }
    }
}
