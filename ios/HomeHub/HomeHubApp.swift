import SwiftUI
import UIKit
import HomeHubCore

@main
struct HomeHubApp: App {
    @StateObject private var vm = HomeModel()
    /// tv-remote's view model (the Android TV page and its blocks), shared with Settings.
    @StateObject private var tvVm = RemoteViewModel()
    /// The TV page and its blocks: the Hisense TV over its own remote protocol.
    @StateObject private var hisenseVm = TvViewModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(vm)
                .environmentObject(tvVm)
                .environmentObject(hisenseVm)
                // The Android TV page's volume keys go to the TV's own remote once it is paired.
                .onAppear {
                    tvVm.tvRemote = hisenseVm
                    // Both TV pages' volume keys go to the amplifier instead when Settings > TV says so.
                    tvVm.amp = vm
                    hisenseVm.amp = vm
                }
                // A shared setup link (docs/SHARING.md) opened from the camera; nothing changes before the user confirms.
                .onOpenURL { url in
                    if url.scheme == "homehub" { vm.offerImport(url.absoluteString) }
                }
        }
    }
}

/// The router (Android's MainActivity `App`): the page to show on the themed background, the back gesture, messages,
/// the import dialog, keep-awake and theater mode on control pages.
struct ContentView: View {
    @EnvironmentObject private var vm: HomeModel
    @EnvironmentObject private var tvVm: RemoteViewModel
    /// tv-remote's keys look at it while a page swipes; pages that swipe bring their own.
    @StateObject private var pageDrag = PageDragState()
    @ObservedObject private var demoLog = DemoLog.shared
    @State private var toast: String?
    @State private var toastTask: Task<Void, Never>?

    private var term: TermTheme {
        TermTheme(style: vm.appearance.style, palette: Palette.byId(vm.appearance.palette), scanlines: vm.appearance.scanlines, corners: vm.appearance.corners,
                  backdrop: vm.appearance.backdrop, keyScale: CGFloat(vm.appearance.keySize.scale), textScale: CGFloat(vm.appearance.textSize.scale))
    }

    private var control: Bool { [.amp, .tv, .tvIr, .hdmi, .page].contains(vm.section) }

    var body: some View {
        ZStack(alignment: .bottom) {
            TermBackground()
            page
                // Back (the header's key, the edge swipe, VoiceOver's escape) as Android's system back: the innermost
                // open state first (an edit mode, a Settings page, pairing), else the menu.
                .environment(\.backAction, vm.section == .menu ? nil : { vm.goBack() })
                .accessibilityAction(.escape) { if vm.section != .menu { vm.goBack() } }
                // iOS has no back button: a swipe in from the left edge, in the margin beside the controls.
                .overlay(alignment: .leading) {
                    if vm.section != .menu {
                        Color.clear.frame(width: 14).contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 12).onEnded { v in
                                if v.translation.width > 60 && abs(v.translation.height) < 80 { vm.goBack() }
                            })
                            .accessibilityHidden(true)
                    }
                }
            if term.crt && term.scanlines { CrtOverlay() }
            if let toast { Toast(text: toast).transition(.opacity) }
            if let shared = vm.pendingImport {
                ImportDialog(setup: shared, localDeviceIds: Set(vm.devices.map(\.id)), onConfirm: { takePrefs in
                    vm.confirmImport(takePrefs)
                    tvVm.reloadShared() // the TV for volume, remote settings and app shortcuts
                }, onCancel: { vm.cancelImport() })
            }
            if Demo.enabled {
                // Lets UI tests see which keys were pressed.
                let keys = demoLog.keys.joined(separator: ",")
                Text(keys).font(.system(size: 1)).opacity(0.01).frame(width: 1, height: 1)
                    .accessibilityIdentifier("demo-keys").accessibilityLabel(keys).allowsHitTesting(false)
            }
        }
        .environmentObject(pageDrag)
        .environment(\.term, term)
        .environment(\.haptics, tvVm.settings.haptics)
        .foregroundColor(term.text)
        .preferredColorScheme(.dark)
        .modifier(KeepAwakeAndTheater(keepAwake: control && tvVm.settings.keepAwake, theater: control && tvVm.settings.theater && !vm.pageEditing))
        .onChange(of: vm.message) { m in
            guard let m else { return }
            vm.message = nil
            show(m)
        }
        .onChange(of: vm.backHint) { on in
            if on {
                show("Swipe in from the left edge (or tap the back key) to return to the menu")
                vm.hintShown()
            }
        }
        .onAppear { if Demo.importDialog { vm.offerImport(Demo.importLink) } }
    }

    private func show(_ text: String) {
        UIAccessibility.post(notification: .announcement, argument: text) // TalkBack reads Android's snackbars too
        toastTask?.cancel()
        withAnimation { toast = text }
        toastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            if !Task.isCancelled { withAnimation { toast = nil } }
        }
    }

    private var tvLinks: TvPageLinks {
        TvPageLinks(
            tvChosen: tvVm.audioTv != nil,
            // Wake-on-LAN to the TV set up in Settings > TV: its MAC address.
            wake: { tvVm.wakeTv() },
            message: { vm.message = $0 },
            openSettings: { vm.openSettings(.tv, from: .tvIr) },
            openAndroidTv: { vm.open(.tv) }
        )
    }

    @ViewBuilder private var page: some View {
        switch vm.section {
        case .menu: MenuScreen()
        case .switches: SwitchesScreen()
        case .amp: AmpScreen()
        case .tv: TvSection(onAddApp: { vm.openSettings(.apps, from: .tv) }, onSwitchToTv: { vm.open(.tvIr) })
        // The section keeps its stored name from when the page went through the IR Bridge.
        case .tvIr: TvScreen(title: vm.title(.tvIr), links: tvLinks)
        case .hdmi: HdmiScreen()
        case .page: CustomPageScreen()
        case .settings: SettingsScreen()
        }
    }
}

/// "Keep screen awake" and "Theater mode" (Settings > Remote), on every control page: no screen timeout, and a dimmed
/// screen when nothing was touched for 10 s; any touch brings it back. Touches are only watched, never taken, and only
/// while theater mode is on.
private struct KeepAwakeAndTheater: ViewModifier {
    let keepAwake: Bool
    let theater: Bool
    @Environment(\.scenePhase) private var phase
    /// The last touch, outside SwiftUI's state so touches do not redraw the page (Android keeps it outside Compose too).
    @State private var lastTouch = TouchClock()
    @State private var dimmed = false
    @State private var savedBrightness: CGFloat = 1

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in touched() }, including: theater ? .all : .subviews)
            .onChange(of: keepAwake) { _ in applyKeepAwake() }
            .onChange(of: phase) { _ in
                if phase != .active { setDim(false) }
                applyKeepAwake()
            }
            .onAppear { applyKeepAwake() }
            // Checks once a second (every 200 ms while dimmed), as on Android; stops when theater mode is off.
            .task(id: theater && phase == .active) {
                guard theater && phase == .active else { setDim(false); return }
                lastTouch.at = Date()
                while !Task.isCancelled {
                    setDim(Date().timeIntervalSince(lastTouch.at) > 10)
                    try? await Task.sleep(nanoseconds: dimmed ? 200_000_000 : 1_000_000_000)
                }
            }
    }

    private func applyKeepAwake() { UIApplication.shared.isIdleTimerDisabled = keepAwake && phase == .active }

    private func touched() {
        lastTouch.at = Date()
        if dimmed { setDim(false) }
    }

    private func setDim(_ on: Bool) {
        guard on != dimmed else { return }
        dimmed = on
        if on {
            savedBrightness = UIScreen.main.brightness
            UIScreen.main.brightness = 0.01
        } else {
            UIScreen.main.brightness = savedBrightness
        }
    }
}

/// When the screen was last touched.
private final class TouchClock {
    var at = Date()
}
