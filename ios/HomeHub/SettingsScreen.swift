import SwiftUI
import UIKit
import UniformTypeIdentifiers
import HomeHubCore

// MARK: - building blocks (tv-remote's settings parts)

/// The big round back button of the settings screens.
struct BackButton: View {
    @Environment(\.term) private var term
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Glyph(name: "arrow-left", color: term.primary, size: 26, strokeWidth: 2.6)
                .frame(width: 52, height: 52)
                .pane(term.square ? term.controlShape : .round)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Back")
        .accessibilityIdentifier("back")
    }
}

/// A screen title with the back button in front.
struct ScreenHeader: View {
    @Environment(\.term) private var term
    let title: String
    let onBack: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            BackButton(action: onBack)
            Text(title).font(term.font(24, bold: true)).foregroundColor(term.text).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
        }
    }
}

/// A section headline with a divider above and an optional "i" that unfolds an explanation.
struct SettingsSection: View {
    @Environment(\.term) private var term
    let title: String
    var info: String?
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(term.border.opacity(0.5)).frame(height: 1).padding(.top, 16).padding(.bottom, 4)
            HStack(spacing: 0) {
                Text(title).font(term.font(13, bold: true)).foregroundColor(term.primary).accessibilityAddTraits(.isHeader)
                if info != nil { InfoButton(subject: title, open: open) { open.toggle() } }
                Spacer(minLength: 0)
            }
            .frame(height: 32)
            if let info, open { InfoText(text: info).padding(.bottom, 4) }
            Spacer().frame(height: 6)
        }
    }
}

/// A small "i" that unfolds an explanation: keeps the lists short, the detail one tap away.
struct InfoButton: View {
    @Environment(\.term) private var term
    /// What the details are about, for VoiceOver.
    let subject: String
    let open: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Glyph(name: "info", color: open ? term.primary : term.dim, size: 18).frame(width: 40, height: 40).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .frame(width: 40, height: 32)
        .accessibilityLabel((open ? "Hide details: " : "Show details: ") + subject)
    }
}

struct InfoText: View {
    @Environment(\.term) private var term
    let text: String
    var body: some View { Text(text).font(term.font(12)).foregroundColor(term.dim).fixedSize(horizontal: false, vertical: true) }
}

/// A bordered panel for a section's content.
struct SectionCard<Content: View>: View {
    @Environment(\.term) private var term
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .padding(.horizontal, 16).padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(term.controlShape.strokeBorder(term.border, lineWidth: 1))
            .clipShape(term.controlShape)
    }
}

/// A row that opens another page: bordered, with a summary and a chevron, so it reads as tappable.
struct NavRow: View {
    @Environment(\.term) private var term
    let title: String
    let subtitle: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(term.font(17, bold: true)).foregroundColor(term.text).lineLimit(1)
                    Text(subtitle).font(term.font(12)).foregroundColor(term.dim).lineLimit(1)
                }
                Spacer(minLength: 0)
                Glyph(name: "right", color: term.primary, size: 22, strokeWidth: 2.6)
            }
            .padding(16)
            .pane()
            .contentShape(term.controlShape)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(subtitle)")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("nav-" + title)
    }
}

struct SwitchRow: View {
    @Environment(\.term) private var term
    let title: String
    let info: String
    let isOn: Bool
    let onChange: (Bool) -> Void
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Text(title).font(term.font(16, bold: true)).foregroundColor(term.text).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                InfoButton(subject: title, open: open) { open.toggle() }
                Spacer(minLength: 8)
                Toggle("", isOn: Binding(get: { isOn }, set: onChange))
                    .labelsHidden().tint(term.primary)
                    .accessibilityLabel(title).accessibilityIdentifier("switch-" + title)
            }
            if open { InfoText(text: info).padding(.bottom, 8).padding(.trailing, 64) }
        }
        .padding(.vertical, 2)
    }
}

/// A check result with a mark, so it does not rely on colour alone.
private struct CheckResult: View {
    @Environment(\.term) private var term
    let ok: Bool
    let text: String
    var body: some View { TText((ok ? "✓ " : "✗ ") + text, size: 13, color: ok ? term.primary : term.warn).fixedSize(horizontal: false, vertical: true) }
}

// MARK: - Settings

/// The pages under Settings (their titles); nil is the overview.
enum SettingsPage: String, CaseIterable {
    case devices = "Devices", bridge = "IR Bridge", remote = "Remote", tv = "TV", androidTv = "Android TV", apps = "App Shortcuts",
         look = "Look", share = "Share"

    var parent: SettingsPage? { self == .apps ? .androidTv : nil }
}

/// Settings: an overview with one row per topic and a short summary; each row opens its own page (docs/DESIGN.md).
/// Back goes from a page to the overview, from the overview to the menu.
struct SettingsScreen: View {
    @EnvironmentObject private var vm: HomeModel
    @EnvironmentObject private var tvVm: RemoteViewModel
    @EnvironmentObject private var hisense: TvViewModel
    @Environment(\.term) private var term
    @State private var page: SettingsPage?
    /// Opened at a page by another page (the Android TV page's "+": app shortcuts)? Then back returns there.
    @State private var direct: SettingsPage?
    @State private var returnTo: AppSection?
    @State private var started = false
    /// The share dialog covers the whole screen, above the scrolling page.
    @State private var sharing = Demo.enabled && Demo.settingsPage == "Share QR"

    var body: some View {
        ZStack {
            scrolling
            if sharing { ShareDialog(onDismiss: { sharing = false }) }
        }
    }

    private var scrolling: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ScreenHeader(title: page?.rawValue ?? "Settings", onBack: goBack)
                Spacer().frame(height: 2)
                switch page {
                case nil: overview
                case .devices: DevicesPage()
                case .bridge: BridgePage()
                case .remote: RemoteSettingsPage()
                // "Pair" starts the pairing and shows it where it runs: on the TV page.
                case .tv: TvSettingsPage(onPair: { hisense.startPairing(); vm.open(.tvIr) })
                case .androidTv: AndroidTvSettingsPage(onApps: { page = .apps }, onAddTv: { tvVm.beginAddTv(); vm.open(.tv) })
                case .apps: AppShortcutsScreen()
                case .look: LookPage()
                case .share: SharePage(onShow: { sharing = true })
                }
            }
            .padding(.init(top: Dimens.topPadding, leading: 20, bottom: 32, trailing: 20))
        }
        // Back goes from a page to the overview (or where it was opened from), from the overview to the menu.
        .backHandler(enabled: page != nil) { goBack() }
        .backHandler(enabled: sharing) { sharing = false }
        .onAppear {
            guard !started else { return }
            started = true
            if let entry = vm.settingsEntry {
                direct = entry.page
                returnTo = entry.from
                page = direct
                vm.settingsEntry = nil
            } else if Demo.enabled, let name = Demo.settingsPage {
                page = name == "Share QR" ? .share : SettingsPage(rawValue: name)
            }
        }
    }

    private func goBack() {
        if page == nil { vm.back() } else if page == direct, let returnTo { vm.open(returnTo) } else { page = page?.parent }
    }

    @ViewBuilder private var overview: some View {
        let outputs = vm.devices.reduce(0) { $0 + $1.channels }
        NavRow(title: "Devices", subtitle: vm.devices.isEmpty ? "None yet" : "Shelly · \(vm.devices.count) devices, \(outputs) outputs") { page = .devices }
        NavRow(title: "IR Bridge", subtitle: vm.irBridge.isEmpty ? "Not set up" : vm.bridgeCheck.map { $0.ok ? "✓ Works" : "✗ Check failed" } ?? "Set up") { page = .bridge }
        let r = tvVm.settings
        let remote = [r.haptics ? "haptics" : nil, r.keepAwake ? "keep awake" : nil, r.theater ? "theater" : nil].compactMap { $0 }.joined(separator: ", ")
        NavRow(title: "Remote", subtitle: remote.isEmpty ? "Keys and screen" : remote.capitalizedFirst) { page = .remote }
        NavRow(title: "TV", subtitle: tvLine) { page = .tv }
        NavRow(title: "Android TV", subtitle: tvVm.paired.map { "\($0.name) · app shortcuts" } ?? "No stick paired yet") { page = .androidTv }
        NavRow(title: "Look", subtitle: "\(vm.appearance.style.label) · \(Palette.byId(vm.appearance.palette).name)") { page = .look }
        NavRow(title: "Share", subtitle: "With another phone") { page = .share }
        InfoText(text: "Home Hub \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") · talks only to devices on your network.")
            .padding(.top, 12)
    }
}

extension SettingsScreen {
    /// The TV row's summary: what is set up for the TV.
    fileprivate var tvLine: String {
        guard let tv = tvVm.audioTv else { return "Not set up" }
        return tv.name + " · volume" + (tv.mac != nil ? ", Wake-on-LAN" : "") + (hisense.paired ? ", remote" : "")
    }
}

private struct DevicesPage: View {
    @EnvironmentObject private var vm: HomeModel
    @Environment(\.term) private var term

    var body: some View {
        TButton(action: vm.discover) { Text(vm.discovering ? "Searching…" : "Find devices").frame(maxWidth: .infinity, minHeight: 44) }
            .disabled(vm.discovering)
            .accessibilityIdentifier("find-devices")
        InfoText(text: "Home Wi-Fi only. Allow local network access when iOS asks. Fixed addresses in the router keep them found.")
        if !vm.devices.isEmpty {
            SettingsSection(title: "Shelly · \(vm.devices.count) devices, \(vm.devices.reduce(0) { $0 + $1.channels }) outputs")
            SectionCard {
                ForEach(Array(vm.devices.enumerated()), id: \.element.id) { i, d in
                    if i > 0 { Rectangle().fill(term.border.opacity(0.5)).frame(height: 1) }
                    VStack(alignment: .leading, spacing: 2) {
                        TText("\(d.app) · \(d.channels) output\(d.channels > 1 ? "s" : "")", bold: true)
                        TText(d.address + " · " + (0..<d.channels).map { d.nameOf($0) }.joined(separator: " · "), size: 12, color: term.dim)
                    }
                    .padding(.vertical, 10)
                }
            }
        }
    }
}

private struct BridgePage: View {
    @EnvironmentObject private var vm: HomeModel
    @Environment(\.term) private var term
    @State private var editing = false
    @State private var address = ""
    @State private var user = ""
    @State private var password = ""
    @State private var showPassword = false

    var body: some View {
        if editing {
            VStack(alignment: .leading, spacing: 10) {
                TField(label: "Address", text: $address, keyboard: .URL)
                TField(label: "User", text: $user, keyboard: .asciiCapable)
                HStack(alignment: .bottom) {
                    TField(label: "Password", text: $password, secure: !showPassword, keyboard: .asciiCapable)
                    TButton(kind: .text, action: { showPassword.toggle() }) { Text(showPassword ? "Hide" : "Show") }
                }
                TButton(kind: .outlined, action: { vm.checkBridge(address: address, user: user, password: password) }) {
                    Text(vm.checkingBridge ? "Checking…" : "Check").frame(maxWidth: .infinity, minHeight: 40)
                }
                .disabled(vm.checkingBridge)
                if let r = vm.bridgeCheck { CheckResult(ok: r.ok, text: r.text) }
                InfoText(text: "From the firmware: web_username and web_password.")
                HStack {
                    TButton(kind: .text, action: { editing = false }) { Text("Cancel") }
                    Spacer()
                    TButton(action: { vm.saveBridge(address: address, user: user, password: password); editing = false }) { Text("Save") }
                        .accessibilityIdentifier("save-bridge")
                }
            }
        } else {
            SectionCard {
                VStack(alignment: .leading, spacing: 2) {
                    if vm.irBridge.isEmpty {
                        TText("Not set up", bold: true)
                        InfoText(text: "Sends the IR codes for the amplifier and the HDMI Switch.")
                    } else {
                        TText(vm.irBridge, bold: true)
                        InfoText(text: vm.bridgeLogin.map { "Login: \($0.user)" } ?? "No login")
                    }
                }
                .padding(.vertical, 10)
            }
            HStack(spacing: Dimens.gap) {
                TButton(kind: .outlined, action: {
                    address = vm.irBridge; user = vm.bridgeLogin?.user ?? ""; password = vm.bridgeLogin?.password ?? ""
                    editing = true
                }) { Text(vm.irBridge.isEmpty ? "Set up" : "Change").frame(maxWidth: .infinity, minHeight: 44) }
                    .accessibilityIdentifier("bridge-setup")
                if !vm.irBridge.isEmpty {
                    TButton(kind: .outlined, action: { vm.checkBridge() }) { Text(vm.checkingBridge ? "Checking…" : "Check").frame(maxWidth: .infinity, minHeight: 44) }
                        .disabled(vm.checkingBridge)
                }
            }
            if let r = vm.bridgeCheck { CheckResult(ok: r.ok, text: r.text) }
        }
    }
}

/// A row of equal cards, one per choice, the selected one marked with a check (and spoken as selected).
private struct ChoiceRow<T: Hashable>: View {
    @Environment(\.term) private var term
    let items: [T]
    let selected: T
    let label: KeyPath<T, String>
    let identifier: (T) -> String
    let onSelect: (T) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach(items, id: \.self) { item in
                let on = item == selected
                let text = item[keyPath: label]
                Button { onSelect(item) } label: {
                    // The check sits under the label, so even the largest text has the whole width.
                    VStack(alignment: .leading, spacing: 6) {
                        Text(text).font(term.font(15, bold: true)).foregroundColor(on ? term.primary : term.text).lineLimit(1)
                        ZStack { if on { Glyph(name: "check", color: term.primary, size: 18, strokeWidth: 3) } }.frame(height: 18)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .overlay(term.controlShape.strokeBorder(on ? term.primary : term.border, lineWidth: on ? 2 : 1))
                    .contentShape(term.controlShape)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(text + (on ? ", selected" : ""))
                .accessibilityIdentifier(identifier(item))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Style (two cards), scanlines for the CRT style, corners, background, key and text size, the palettes, and the app icon (iOS asks before every change).
private struct LookPage: View {
    @EnvironmentObject private var vm: HomeModel
    @Environment(\.term) private var term

    var body: some View {
        let look = vm.appearance
        SettingsSection(title: "Style")
        HStack(alignment: .top, spacing: 10) {
            ForEach(UiStyle.allCases, id: \.self) { style in
                let selected = look.style == style
                Button { vm.updateAppearance { $0.style = style } } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(style.label).font(term.font(16, bold: true)).foregroundColor(selected ? term.primary : term.text)
                        Text(style.blurb).font(term.font(12)).foregroundColor(term.dim)
                    }
                    .padding(.init(top: 12, leading: 12, bottom: 12, trailing: 30))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .overlay(term.controlShape.strokeBorder(selected ? term.primary : term.border, lineWidth: selected ? 2 : 1))
                    .overlay(alignment: .topTrailing) { if selected { Glyph(name: "check", color: term.primary, size: 18, strokeWidth: 3).padding(8) } }
                    .contentShape(term.controlShape)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(style.label + (selected ? ", selected" : ""))
                .accessibilityIdentifier("style-\(style.rawValue)")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        if look.style == .crt {
            Spacer().frame(height: 10)
            SectionCard {
                SwitchRow(title: "Scanlines", info: "Fine horizontal lines and a darker rim, like an old monitor.", isOn: look.scanlines) { on in
                    vm.updateAppearance { $0.scanlines = on }
                }
            }
        }
        SettingsSection(title: "Corners")
        ChoiceRow(items: Corners.allCases, selected: look.corners, label: \.label, identifier: { "corners-" + $0.rawValue }) { c in
            vm.updateAppearance { $0.corners = c }
        }
        InfoText(text: "Auto follows the style: square for Neon CRT, round for Glass.")
        SettingsSection(title: "Background")
        ChoiceRow(items: Backdrop.allCases, selected: look.backdrop, label: \.label, identifier: { "backdrop-" + $0.rawValue }) { b in
            vm.updateAppearance { $0.backdrop = b }
        }
        InfoText(text: "Glow only shows in the Glass style. Black saves battery on OLED screens.")
        SettingsSection(title: "Key size")
        ChoiceRow(items: KeySize.allCases, selected: look.keySize, label: \.label, identifier: { "keysize-" + $0.rawValue }) { k in
            vm.updateAppearance { $0.keySize = k }
        }
        SettingsSection(title: "Text size")
        ChoiceRow(items: TextSize.allCases, selected: look.textSize, label: \.label, identifier: { "textsize-" + $0.rawValue }) { t in
            vm.updateAppearance { $0.textSize = t }
        }
        SettingsSection(title: "Colors")
        VStack(spacing: 10) {
            ForEach(Array(stride(from: 0, to: PaletteData.all.count, by: 2)), id: \.self) { start in
                HStack(alignment: .top, spacing: 10) {
                    ForEach(PaletteData.all[start..<min(start + 2, PaletteData.all.count)], id: \.id) { palette in
                        PaletteChip(palette: palette, selected: palette.id == Palette.byId(look.palette).id) {
                            vm.updateAppearance { $0.palette = palette.id }
                        }
                    }
                    if start + 1 >= PaletteData.all.count { Spacer().frame(maxWidth: .infinity) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        SettingsSection(title: "App icon", info: "One icon per palette. iOS asks each time it changes, so it does not follow the colours.")
        let current = vm.appIcon.isEmpty ? "neon" : vm.appIcon
        VStack(spacing: 10) {
            ForEach(Array(stride(from: 0, to: PaletteData.all.count, by: 4)), id: \.self) { start in
                HStack(alignment: .top, spacing: 10) {
                    ForEach(PaletteData.all[start..<min(start + 4, PaletteData.all.count)], id: \.id) { palette in
                        let selected = palette.id == current
                        Button { vm.pickIcon(palette.id) } label: {
                            VStack(spacing: 6) {
                                AppIconPreview(palette: palette.id, size: 52)
                                Text(palette.name).font(term.font(11)).foregroundColor(selected ? term.primary : term.text).lineLimit(2).multilineTextAlignment(.center)
                            }
                            .padding(.vertical, 8).frame(maxWidth: .infinity)
                            .overlay(term.controlShape.strokeBorder(selected ? term.primary : term.border, lineWidth: selected ? 2 : 1))
                            .contentShape(term.controlShape)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("App icon: \(palette.name)" + (selected ? ", selected" : ""))
                        .accessibilityIdentifier("icon-" + palette.id)
                    }
                    if start + 4 > PaletteData.all.count {
                        ForEach(0..<(start + 4 - PaletteData.all.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity) }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        TButton(kind: .text, action: { vm.pickIcon(look.palette) }) { Text("Use the icon of the current colors") }
    }
}

/// A palette drawn in its own colours: name, swatches, a check when selected.
private struct PaletteChip: View {
    @Environment(\.term) private var term
    let palette: Palette
    let selected: Bool
    let action: () -> Void

    var body: some View {
        let shape = term.controlShape
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Text(palette.name).font(term.font(14, bold: true)).foregroundColor(Color(hex: palette.text)).lineLimit(1)
                // Pride shows its six stripes, the others their four main colours.
                let dots = palette.stripes ?? [palette.primary, palette.action, palette.soft, palette.text]
                HStack(spacing: dots.count > 4 ? 4 : 6) {
                    ForEach(Array(dots.enumerated()), id: \.offset) { _, c in Circle().fill(Color(hex: c)).frame(width: dots.count > 4 ? 16 : 18, height: dots.count > 4 ? 16 : 18) }
                }
            }
            .padding(.init(top: 12, leading: 12, bottom: 12, trailing: 30))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(shape.fill(Color(hex: palette.bg)))
            .overlay(shape.strokeBorder(selected ? Color(hex: palette.primary) : Color(hex: palette.border), lineWidth: selected ? 3 : 1))
            .overlay(alignment: .topTrailing) { if selected { Glyph(name: "check", color: Color(hex: palette.primary), size: 18, strokeWidth: 3).padding(8) } }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(palette.name + (selected ? ", selected" : ""))
        .accessibilityIdentifier("palette-" + palette.id)
    }
}

private struct SharePage: View {
    @EnvironmentObject private var vm: HomeModel
    let onShow: () -> Void

    var body: some View {
        TButton(action: onShow) { Text("Show QR code").frame(maxWidth: .infinity, minHeight: 44) }
            .disabled(vm.devices.isEmpty && vm.irBridge.isEmpty && !Demo.enabled)
            .accessibilityIdentifier("show-qr")
        TButton(kind: .outlined, action: {
            let text = UIPasteboard.general.string ?? ""
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                vm.message = "The clipboard is empty. Copy the setup link first."
            } else {
                vm.offerImport(text)
            }
        }) { Text("Paste link").frame(maxWidth: .infinity, minHeight: 44) }
        InfoText(text: "Take over another phone's setup: scan its QR code with the Camera app, or copy its link and tap \"Paste link\".")
    }
}

// MARK: - the TV pages (tv-remote's settings, split over three pages)

/// Settings > Remote: haptics, keep awake and theater mode for every control page; smooth press for the stick.
private struct RemoteSettingsPage: View {
    @EnvironmentObject private var vm: RemoteViewModel

    var body: some View {
        let s = vm.settings
        SettingsSection(title: "Keys and screen")
        SectionCard {
            SwitchRow(title: "Haptic feedback", info: "Vibrate when a key is pressed.", isOn: s.haptics) { v in vm.updateSettings { $0.haptics = v } }
            SwitchRow(title: "Keep screen awake",
                      info: "The screen stays on while a control page is open.",
                      isOn: s.keepAwake) { v in vm.updateSettings { $0.keepAwake = v } }
            SwitchRow(title: "Theater mode",
                      info: "Dims a control page when it is left alone.",
                      isOn: s.theater) { v in vm.updateSettings { $0.theater = v } }
        }
        SettingsSection(title: "Android TV")
        SectionCard {
            SwitchRow(title: "Smooth press", info: "A held key repeats, like on a physical remote.",
                      isOn: s.smoothPress) { v in vm.updateSettings { $0.smoothPress = v } }
        }
    }
}

/// Settings > TV: which TV it is (its address, volume over UPnP, Wake-on-LAN) and its remote control (the TV page):
/// the certificate import and the pairing. `onPair` goes to the TV page, where pairing runs.
private struct TvSettingsPage: View {
    @EnvironmentObject private var vm: RemoteViewModel
    /// Observed so the volume line follows the pairing made or forgotten below.
    @EnvironmentObject private var hisense: TvViewModel
    @Environment(\.term) private var term
    let onPair: () -> Void
    @State private var choosing = false
    @State private var waited = false

    var body: some View {
        SettingsSection(
            title: "Volume and power",
            info: "Once paired below, the volume keys use the TV's own remote. Before that they use UPnP, where the TV asks on screen "
                + "once. Wake-on-LAN needs the TV's MAC address and works from full standby, a few minutes after switching off."
        )
        SectionCard {
            let current = vm.audioTv
            HStack {
                VStack(alignment: .leading, spacing: 0) {
                    Text(current?.name ?? "No TV chosen").font(term.font(16, bold: true)).foregroundColor(term.text).lineLimit(1)
                    Text(status(current)).font(term.font(12)).foregroundColor(term.dim)
                }
                Spacer(minLength: 0)
                TButton(kind: .text, action: { choosing = true }) { Text(current == nil ? "Choose" : "Change") }
                if current != nil { TButton(kind: .text, action: { vm.setAudioTv(nil) }) { Text("Remove") } }
            }
            .padding(.vertical, 4)
            Text("Volume keys control").font(term.font(16, bold: true)).foregroundColor(term.text)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
            ChoiceRow(items: VolumeTarget.allCases, selected: vm.settings.volumeTarget, label: \.label, identifier: { "volume-" + $0.rawValue }) { t in
                vm.updateSettings { $0 = $0.with(t) }
            }
            Text(targetInfo(current)).font(term.font(12)).foregroundColor(term.dim)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 4)
            if let current {
                MacField(initial: current.mac ?? "").id(current.name)
            }
        }
        // The volume is read only while a remote page or this one is shown; give the first reading a moment.
        .onAppear { vm.showAudioStatus(true) }
        .onDisappear { vm.showAudioStatus(false) }
        .task(id: vm.audioTv?.host) {
            waited = false
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            waited = true
        }
        .sheet(isPresented: $choosing) { ChooseAudioTvSheet().themed(term).environmentObject(vm) }
        TvRemoteSection(onPair: onPair)
    }

    private func targetInfo(_ current: AudioTv?) -> String {
        switch vm.settings.volumeTarget {
        case .amplifier:
            if vm.amp?.ampReady == true { return "On the TV and Android TV pages, through the IR Bridge. The amplifier reports no level, so none is shown." }
            return "Set up the IR Bridge first (Settings > IR Bridge). Until then the keys go to the \(vm.settings.tvVolume && current != nil ? "TV" : "stick")."
        case .tv:
            return current == nil ? "Choose the TV above first. Until then the keys go to the stick." : "The TV's own remote once paired below, UPnP before that."
        case .stick:
            return "The stick passes them on over HDMI."
        }
    }

    private func status(_ current: AudioTv?) -> String {
        if vm.ampTakesVolume { return "Volume: the amplifier (IR Bridge)" }
        guard let current else { return "Volume: the stick" }
        // Paired below: the volume keys use the TV's own remote, and UPnP (which makes the TV ask) rests.
        if vm.tvRemoteTakesVolume { return "Volume: the TV's own remote (paired below)" }
        if vm.settings.tvVolume && !current.hasRenderer { return "Remote only: pair below for its volume keys" }
        if let audio = vm.audio { return "Connected, volume \(audio.level)" }
        if !waited || !vm.settings.tvVolume { return vm.settings.tvVolume ? "Checking…" : "Volume keys go to the stick" }
        return "Not answering (TV off?)"
    }
}

/// Why a picked file cannot be used, in a few words.
private struct FileProblem: Error {
    let reason: String
}

/// A picked file as text, or why it cannot be read (a file far larger than a certificate is refused).
private func readSmallText(_ url: URL) -> Result<String, Error> {
    let limit = 64 * 1024
    // A file from the picker lies outside the app's sandbox: access is granted for the time of the read.
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    do {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        if data.count > limit { return .failure(FileProblem(reason: "larger than 64 KB")) }
        return .success(String(decoding: data, as: UTF8.self))
    } catch {
        return .failure(error)
    }
}

/// The picked files as one text, or the message for the first that cannot be read. Blocking: off the main thread.
private func readCertificateFiles(_ urls: [URL]) -> Result<String, FileProblem> {
    var texts = [String]()
    for url in urls {
        switch readSmallText(url) {
        case .success(let text): texts.append(text)
        case .failure(let error):
            let reason = (error as? FileProblem)?.reason ?? error.localizedDescription
            return .failure(FileProblem(reason: "Cannot read \(url.lastPathComponent): \(reason)"))
        }
    }
    return .success(texts.joined(separator: "\n"))
}

/// The TV page's two prerequisites: Hisense's client certificate (imported from the user's file) and the pairing.
private struct TvRemoteSection: View {
    @EnvironmentObject private var tv: TvViewModel
    @Environment(\.term) private var term
    let onPair: () -> Void
    @State private var error: String?
    @State private var picking = false

    var body: some View {
        SettingsSection(
            title: "Remote control",
            info: "Needs Hisense's client certificate: a PEM file with the certificate and its key. Stored encrypted, never shared. "
                + "Then pair on the TV page."
        )
        SectionCard {
            certificateRow
            if let error { TText("⚠ " + error, size: 12, color: term.warn).fixedSize(horizontal: false, vertical: true).padding(.bottom, 8) }
            pairingRow
        }
        // One file with both, or the certificate and its key as two files picked together.
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard let urls = try? result.get(), !urls.isEmpty else { return }
            picked(urls)
        }
    }

    /// Off the main thread: a cloud folder downloads the file first.
    private func picked(_ urls: [URL]) {
        Task { @MainActor in
            let read = await Task.detached { readCertificateFiles(urls) }.value
            switch read {
            case .success(let text): error = tv.importCertificate(text)
            case .failure(let problem): error = problem.reason
            }
        }
    }

    private func row(_ title: String, _ line: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(term.font(16, bold: true)).foregroundColor(term.text).lineLimit(1)
            Text(line).font(term.font(12)).foregroundColor(term.dim)
        }
    }

    private var certificateRow: some View {
        HStack {
            row("Certificate", tv.certificate ?? "Not imported")
            Spacer(minLength: 0)
            TButton(kind: .text, action: { picking = true }) { Text(tv.certificate == nil ? "Import" : "Replace") }
                .accessibilityIdentifier("tv-certificate-import")
            if tv.certificate != nil {
                TButton(kind: .text, action: { error = nil; tv.removeCertificate() }) { Text("Remove") }
                    .accessibilityLabel("Remove the certificate")
            }
        }
        .padding(.vertical, 4)
    }

    private var pairingRow: some View {
        HStack {
            row("Pairing", tv.paired ? "Paired" : "Not paired")
            Spacer(minLength: 0)
            TButton(kind: .text, action: onPair) { Text(tv.paired ? "Pair again" : "Pair") }
                .disabled(tv.certificate == nil)
                .accessibilityIdentifier("tv-pair")
            if tv.paired { TButton(kind: .text, action: { tv.forget() }) { Text("Forget") }.accessibilityLabel("Forget the pairing") }
        }
        .padding(.vertical, 4)
    }
}

private struct MacField: View {
    @EnvironmentObject private var vm: RemoteViewModel
    @State private var text: String

    init(initial: String) { _text = State(initialValue: initial) }

    private var valid: Bool { text.trimmingCharacters(in: .whitespaces).isEmpty || Wol.parseMac(text) != nil }

    var body: some View {
        TField(label: "TV MAC address (Wake-on-LAN)", text: $text, placeholder: "AA:BB:CC:DD:EE:FF", capitalization: .characters,
               error: valid ? nil : "Six pairs of hex digits, like AA:BB:CC:DD:EE:FF")
            .onChange(of: text) { value in if valid { vm.setWakeAddress(value) } }
            .padding(.vertical, 8)
    }
}

/// Searches the network for TVs with a UPnP renderer or a Hisense remote port; each is chosen with its own button.
private struct ChooseAudioTvSheet: View {
    @EnvironmentObject private var vm: RemoteViewModel
    @Environment(\.term) private var term
    @Environment(\.dismiss) private var dismiss
    @State private var round = 0
    @State private var found: [AudioTv]?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Choose the TV").font(term.font(22, bold: true)).foregroundColor(term.text)
            if let found {
                if found.isEmpty { Text("Nothing found. The TV must be on and on the same Wi-Fi.").font(term.font(14)).foregroundColor(term.dim) }
                ForEach(found, id: \.host) { item in
                    HStack {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(item.name).font(term.font(16, bold: true)).foregroundColor(term.text).lineLimit(1)
                            Text(item.hasRenderer ? item.host : "\(item.host) · remote only, no UPnP volume").font(term.font(12)).foregroundColor(term.dim)
                        }
                        Spacer(minLength: 0)
                        TButton(kind: .outlined, action: {
                            // Keep the wake address when the same TV is chosen again.
                            var chosen = item
                            if vm.audioTv?.name == item.name { chosen.mac = vm.audioTv?.mac }
                            vm.setAudioTv(chosen)
                            dismiss()
                        }) { Text("Use") }
                    }
                }
            } else {
                Text("Searching…").font(term.font(14)).foregroundColor(term.dim)
            }
            Spacer(minLength: 0)
            HStack {
                TButton(kind: .text, action: { dismiss() }) { Text("Close") }
                Spacer()
                TButton(kind: .text, action: { round += 1 }) { Text("Search again") }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: round) {
            found = nil
            found = Demo.enabled ? [Demo.audioTv] : await discoverAudioTvs()
        }
        .presentationDetents([.medium, .large])
    }
}

/// Settings > Android TV: the paired sticks and the app shortcuts.
private struct AndroidTvSettingsPage: View {
    @EnvironmentObject private var vm: RemoteViewModel
    @Environment(\.term) private var term
    let onApps: () -> Void
    let onAddTv: () -> Void

    var body: some View {
        SettingsSection(title: "Connected TVs")
        SectionCard {
            ForEach(vm.tvs, id: \.name) { item in
                HStack {
                    VStack(alignment: .leading, spacing: 0) {
                        TText(item.name, bold: true).lineLimit(1)
                        if item == vm.paired { TText("In use", size: 12, color: term.primary) }
                    }
                    Spacer(minLength: 0)
                    if item != vm.paired { TButton(kind: .text, action: { vm.selectTv(item) }) { Text("Use") } }
                    TButton(kind: .text, action: { vm.forgetTv(item) }) { Text("Forget") }
                }
                .padding(.vertical, 4)
            }
            TButton(kind: .outlined, action: onAddTv) { Text(vm.tvs.isEmpty ? "Pair a TV…" : "Add a TV…") }.padding(.vertical, 8)
        }
        SettingsSection(title: "Applications")
        NavRow(title: "App Shortcuts", subtitle: "\(vm.apps.count) apps", action: onApps)
    }
}
