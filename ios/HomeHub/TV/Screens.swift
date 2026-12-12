import SwiftUI
import HomeHubCore

private struct BodyText: View {
    @Environment(\.term) private var term
    let text: String
    var color: Color?
    var body: some View { Text(text).font(term.font(16)).foregroundColor(color ?? term.text).fixedSize(horizontal: false, vertical: true) }
}

/// The Android TV page (Android's tv/TvSection.kt): the remote, or finding and pairing a TV when none is paired; its
/// settings and app shortcuts are in Settings > Android TV. Connects while the page is visible and the app is in
/// front, and closes the connection otherwise.
struct TvSection: View {
    @EnvironmentObject private var vm: RemoteViewModel
    let onAddApp: () -> Void
    let onSwitchToTv: () -> Void

    var body: some View {
        Group {
            if vm.pairing != .none {
                PairingScreen(state: vm.pairing)
            } else if let tv = vm.paired, !vm.addingTv {
                RemoteScreen(tv: tv, onAddApp: onAddApp, onSwitchToTv: onSwitchToTv)
            } else {
                // `addingTv`: the user asked to add a TV (here or in Settings), so the search starts at once.
                FindTvScreen(adding: vm.addingTv)
            }
        }
        .modifier(ConnectWhileVisible())
        // Home Hub: the volume keys go to the Hisense TV's own remote once it is paired, so it is connected here too.
        .modifier(ConnectTvWhileVisible(enabled: vm.settings.tvVolume))
        // Back cancels pairing, then adding a TV, before it leaves the page (Android: its BackHandlers).
        .backHandler(enabled: vm.addingTv && vm.pairing == .none) { vm.cancelAddTv() }
        .backHandler(enabled: vm.pairing != .none) { vm.cancelPairing() }
    }
}

/// Connected while this page is shown, `enabled` and the app is in front; closed when any of them ends.
struct ConnectWhileVisible: ViewModifier {
    @EnvironmentObject private var vm: RemoteViewModel
    @Environment(\.scenePhase) private var phase
    var enabled = true
    /// The menu: shows the status only (no volume polling, no looking for a new address).
    var statusOnly = false
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { if enabled { vm.pageShown(id, appActive: phase == .active, statusOnly: statusOnly) } }
            .onDisappear { vm.pageHidden(id) }
            .onChange(of: enabled) { on in
                if on { vm.pageShown(id, appActive: phase == .active, statusOnly: statusOnly) } else { vm.pageHidden(id) }
            }
            .onChange(of: phase) { p in
                guard enabled else { return }
                if p == .active { vm.pageShown(id, appActive: true, statusOnly: statusOnly) } else if p == .background { vm.onBackground() }
            }
    }
}

/// The page frame for finding and pairing: the usual header (its back key cancels), then the content.
private struct FindFrame<Content: View>: View {
    let status: String
    let onCancel: (() -> Void)?
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let onCancel {
                    PageHeader("Android TV", status: status, leading: { BackKeyView(onBack: onCancel) }, trailing: { EmptyView() })
                } else {
                    PageHeader("Android TV", status: status)
                }
                content()
            }
            .padding(.init(top: Dimens.topPadding, leading: Dimens.screenPadding, bottom: 32, trailing: Dimens.screenPadding))
        }
    }
}

struct FindTvScreen: View {
    @EnvironmentObject private var vm: RemoteViewModel
    @Environment(\.term) private var term
    let adding: Bool
    @State private var searching = false
    @State private var found = [FoundTv]()

    var body: some View {
        let cancel: (() -> Void)? = adding ? { vm.cancelAddTv() } : nil
        FindFrame(status: adding ? "Add a TV" : "No stick paired yet", onCancel: cancel) {
            // Discovery runs only on the user's action (AGENTS.md): "Add a TV" was one; with nothing paired, "Find TVs" is.
            if searching || adding || Demo.tvScreen == "find" {
                results
            } else {
                BodyText(text: "The TV must be on, on the same Wi-Fi.")
                TButton(action: { searching = true }) { Text("Find TVs").frame(maxWidth: .infinity, minHeight: 48) }
                    .accessibilityIdentifier("find-tvs")
            }
            if adding { TButton(kind: .text, action: { vm.cancelAddTv() }) { Text("Cancel") } }
        }
    }

    /// The TVs found so far; the search runs while this is shown and stops when it goes away.
    private var results: some View {
        VStack(alignment: .leading, spacing: 16) {
            if found.isEmpty {
                BodyText(text: "Searching… The TV must be on, on the same Wi-Fi.")
                BodyText(text: "If nothing shows up: Settings > Home Hub > Local Network must be on.", color: term.dim)
            } else {
                BodyText(text: "Tap your TV to pair:")
                ForEach(found, id: \.self) { tv in row(tv) }
            }
        }
        .task {
            if Demo.enabled {
                found = [FoundTv(name: "Living room stick", host: "192.0.2.10"), FoundTv(name: "Bedroom TV", host: "192.0.2.11")]
                return
            }
            for await list in discoverTvs() { found = list }
        }
    }

    private func row(_ tv: FoundTv) -> some View {
        let already = vm.tvs.contains { $0.name == tv.name }
        let label = already ? "\(tv.name) (paired – pair again)" : tv.name
        return TButton(action: { vm.startPairing(tv) }) { Text(label).frame(maxWidth: .infinity, minHeight: 48) }
            .accessibilityIdentifier("tv-" + tv.name)
    }
}

struct PairingScreen: View {
    @EnvironmentObject private var vm: RemoteViewModel
    @Environment(\.term) private var term
    let state: PairingUi
    @State private var code = ""
    @FocusState private var focused: Bool

    var body: some View {
        FindFrame(status: "Pairing", onCancel: { vm.cancelPairing() }) {
            switch state {
            case .starting(let tv):
                BodyText(text: "Contacting \(tv.name)…")
            case .waitingForCode(_, let wrong):
                BodyText(text: "Enter the 6-character code shown on the TV.")
                if wrong { BodyText(text: "That code was wrong. The TV shows a new one.", color: term.warn) }
                TextField("Code", text: Binding(
                    get: { code },
                    set: { code = String($0.filter { $0.isLetter || $0.isNumber }.prefix(6)).uppercased() }
                ))
                .font(term.font(22))
                .foregroundColor(term.text)
                .tint(term.primary)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled(true)
                .focused($focused)
                .padding(.horizontal, 14)
                .frame(height: 52)
                .overlay(term.controlShape.strokeBorder(term.border, lineWidth: 1))
                .accessibilityIdentifier("pairing-code")
                TButton(action: { vm.submitCode(code) }) { Text("Pair").frame(maxWidth: .infinity, minHeight: 40) }
                    .disabled(code.count != 6)
            case .failed(let message):
                BodyText(text: "Pairing failed: \(message)", color: term.warn)
            case .none:
                EmptyView()
            }
            TButton(kind: .text, action: vm.cancelPairing) { Text("Cancel") }
        }
        .onAppear { focused = true }
    }
}
