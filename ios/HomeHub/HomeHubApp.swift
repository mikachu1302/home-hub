import SwiftUI
import UIKit
import HomeHubCore

@main
struct HomeHubApp: App {
    @StateObject private var vm = HomeModel()
    /// tv-remote's view model (the Android TV page and its blocks), shared with Settings.
    @StateObject private var tvVm = RemoteViewModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(vm)
                .environmentObject(tvVm)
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
        TermTheme(style: vm.appearance.style, palette: Palette.byId(vm.appearance.palette), scanlines: vm.appearance.scanlines)
    }

    private var control: Bool { [.amp, .tv, .tvIr, .hdmi, .page].contains(vm.section) }

    var body: some View {
        ZStack(alignment: .bottom) {
            TermBackground()
            page
                .environment(\.backAction, vm.section == .menu ? nil : { vm.back() })
                // The way back without a back button (iOS): a swipe in from the left edge, the same on every page.
                .overlay(alignment: .leading) {
                    if vm.section != .menu {
                        Color.clear.frame(width: 18).contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 12).onEnded { v in
                                if v.translation.width > 60 && abs(v.translation.height) < 80 { vm.back() }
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
                }, onCancel: vm.cancelImport)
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
        toastTask?.cancel()
        withAnimation { toast = text }
        toastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            if !Task.isCancelled { withAnimation { toast = nil } }
        }
    }

    @ViewBuilder private var page: some View {
        switch vm.section {
        case .menu: MenuScreen()
        case .switches: SwitchesScreen()
        case .amp: AmpScreen()
        case .tv: TvSection(onAddApp: { vm.openSettings("App shortcuts", from: .tv) })
        case .tvIr: TvIrScreen(onWake: {
            vm.message = tvVm.wakeTv() ? "Wake signal sent (works when the TV is fully in standby)" : "Set the TV's MAC address in Settings > TV"
        })
        case .hdmi: HdmiScreen()
        case .page: CustomPageScreen()
        case .settings: SettingsScreen()
        }
    }
}

/// "Keep screen awake" and "Theater mode" (Settings > Remote), on every control page: no screen timeout, and a dimmed
/// screen when nothing was touched for 10 s; any touch brings it back. Touches are only watched, never taken.
private struct KeepAwakeAndTheater: ViewModifier {
    let keepAwake: Bool
    let theater: Bool
    @Environment(\.scenePhase) private var phase
    @State private var lastTouch = Date()
    @State private var dimmed = false
    @State private var savedBrightness: CGFloat = UIScreen.main.brightness
    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in touched() })
            .onChange(of: keepAwake) { _ in apply() }
            .onChange(of: theater) { on in if !on { setDim(false) } }
            .onChange(of: phase) { _ in
                if phase != .active { setDim(false) }
                apply()
            }
            .onAppear { apply() }
            .onReceive(ticker) { _ in setDim(theater && phase == .active && Date().timeIntervalSince(lastTouch) > 10) }
    }

    private func apply() { UIApplication.shared.isIdleTimerDisabled = keepAwake && phase == .active }

    private func touched() {
        lastTouch = Date()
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
