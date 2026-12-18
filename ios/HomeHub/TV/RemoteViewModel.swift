import Foundation
import SwiftUI
import UIKit
import AVFoundation
import HomeHubCore

enum Link { case idle, connecting, connected, retrying, pinChanged, pairAgain }

/// After this many connections in a row that the stick closed unanswered, the link says "pair again".
private let unansweredLimit = 3

enum VoiceUi { case idle, starting, listening, unavailable }

enum PairingUi: Equatable {
    case none
    case starting(FoundTv)
    case waitingForCode(FoundTv, wrongCode: Bool)
    case failed(String)
}

/// Home Hub: the Hisense TV's own remote, as the Android TV page's volume keys see it (`TvViewModel`).
@MainActor
protocol TvRemoteKeys: AnyObject {
    /// This phone has the certificate and a pairing: the TV's own remote is the way to its volume.
    var remotePaired: Bool { get }
    /// One volume step; false when the TV is not connected.
    func volume(up: Bool) -> Bool
    func mute() -> Bool
}

/// The amplifier's volume keys (the IR Bridge, `HomeModel`), for the TV pages' volume keys when the setting says so.
/// One-way: the amplifier reports nothing, so no page shows a level for it.
@MainActor
protocol AmpVolume: AnyObject {
    /// The IR Bridge is set up.
    var ampReady: Bool { get }
    /// One step; `repeated`: a repeat of a held key (dropped while a press is still on its way).
    func ampVolume(up: Bool, repeated: Bool)
    func ampMute()
}

/// tv-remote's view model (the Android TV page and its blocks): paired TVs, the connection, TV state, voice, its
/// settings. Kept close to tv-remote's; Home Hub's changes: storage through `Store` (shared keys, docs/SHARING.md),
/// a connection only while a page with the remote is visible, and the action steps (`ActionTargets`).
@MainActor
final class RemoteViewModel: ObservableObject, ActionTargets {
    private let store = Store.app
    /// Demo mode: a made-up TV that is always connected, nothing sent over the network.
    private let demo = Demo.enabled
    private let appVersion = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0"

    /// Every paired TV; one of them is the active one the remote controls.
    @Published private(set) var tvs: [PairedTv]
    /// The active TV, nil when none is paired.
    @Published private(set) var paired: PairedTv?
    /// The user is pairing one more TV on top of the ones they have.
    @Published var addingTv = false
    @Published private(set) var link: Link = .idle
    @Published private(set) var tvState = TvState()
    @Published var pairing: PairingUi = .none
    @Published private(set) var settings: RemoteSettings
    @Published private(set) var apps: [AppShortcut]
    @Published private(set) var voice: VoiceUi = .idle
    /// The TV whose own volume the volume keys control (UPnP), and what it last reported (nil: not reachable).
    @Published private(set) var audioTv: AudioTv?
    @Published private(set) var audio: TvAudio?

    private var connection: RemoteConnection?
    private var pairingSession: PairingSession?
    private var loop: Task<Void, Never>?
    private var retryRequested = false
    /// The connection attempt whose first message may still turn the link to connected (see `connectionLoop`).
    private var currentAttempt: UUID?
    private var voiceHeld = false
    private var voiceStreamer: VoiceStreamer?
    private var audioLoop: Task<Void, Never>?
    private var ramp: Task<Void, Never>?
    private var lastAudioSet = Date.distantPast
    /// Volume steps reach the TV one after the other, in the order of the key presses.
    private let audioSends = SerialQueue()

    init() {
        settings = store.remote
        apps = store.apps
        let list = store.pairedTvs
        tvs = list
        paired = list.indices.contains(store.activeTv) ? list[store.activeTv] : list.first
        audioTv = store.volumeTv
        if demo {
            tvState = Demo.state
            link = .connected
            audio = TvAudio(level: 28, muted: false)
            if Demo.tvScreen == "pairing" { pairing = .waitingForCode(FoundTv(name: "Living room stick", host: "192.0.2.10"), wrongCode: false) }
            if Demo.tvScreen == "find" { addingTv = true }
        }
    }

    private func saveTvs(_ list: [PairedTv], active: PairedTv?) {
        tvs = list
        paired = active
        store.pairedTvs = list
        store.activeTv = active.flatMap { list.firstIndex(of: $0) } ?? 0
    }

    // MARK: - connection

    /// A page with the remote (Android TV page, custom page with its blocks) is on screen. Settings is not one.
    private var visible = false

    /// (Re)connects only while such a page is visible, so Settings never leaves a connection open.
    private func reconnect() {
        if visible { onForeground() }
    }

    /// The pages that show the stick right now, each with whether it only shows the status (the menu). A set, not a
    /// flag: when one page replaces another, SwiftUI may show the new one before the old one is gone.
    private var pages: [UUID: Bool] = [:]
    /// The menu only shows the stick's status: no UPnP polling and no looking for a new address (AGENTS.md, discovery).
    private var statusOnly = false

    func pageShown(_ id: UUID, appActive: Bool, statusOnly: Bool) {
        pages[id] = statusOnly
        if appActive { onForeground(statusOnly: pages.values.allSatisfy { $0 }) }
    }

    func pageHidden(_ id: UUID) {
        guard pages.removeValue(forKey: id) != nil else { return }
        if pages.isEmpty { onBackground() } else { onForeground(statusOnly: pages.values.allSatisfy { $0 }) }
    }

    /// A page with the remote is visible: keep a connection to the paired TV, reconnecting when it drops.
    func onForeground(statusOnly: Bool = false) {
        guard !demo else { return }
        visible = true
        self.statusOnly = statusOnly
        if !statusOnly { startAudio() }
        guard loop == nil, paired != nil else { return }
        loop = Task { [self] in await connectionLoop() }
    }

    /// That page or the app left the screen: close the connection (the TV frees the session; no battery use).
    func onBackground() {
        guard !demo else { return }
        visible = false
        stopConnection()
        stopAudio()
    }

    private func connectionLoop() async {
        var wait: UInt64 = 500
        var failures = 0
        var unanswered = 0 // connections in a row that the stick closed before it said anything
        while !Task.isCancelled {
            guard let tv = paired else { return }
            link = unanswered >= unansweredLimit ? .pairAgain : failures == 0 ? .connecting : .retrying
            let closed = OneShot()
            let answered = Flag()
            let attempt = UUID()
            currentAttempt = attempt
            do {
                let conn = try await RemoteConnection.open(
                    host: tv.host, pin: tv.pin, appVersion: appVersion,
                    onState: { [weak self] state in Task { @MainActor in self?.tvState = state } },
                    onClosed: { _ in closed.fire() },
                    onFirstMessage: { [weak self] in
                        answered.set()
                        // The link is up from the stick's first message, not from the handshake. A message that comes
                        // after this connection ended (another attempt runs, or the page is gone) changes nothing.
                        Task { @MainActor in if self?.currentAttempt == attempt { self?.link = .connected } }
                    }
                )
                if Task.isCancelled { conn.close(); return }
                connection = conn
                await closed.wait()
                if answered.isSet {
                    failures = 0
                    unanswered = 0
                    wait = 500
                } else {
                    // The TLS handshake worked and the stick hung up without a word: it does not know this phone.
                    failures += 1
                    unanswered += 1
                }
            } catch is CancellationError {
                return
            } catch is PinMismatchError {
                // Someone else answers on the TV's address, or the TV was reset: don't retry. (A loop that was already
                // replaced by a newer one leaves that one alone.)
                if Task.isCancelled { return }
                link = .pinChanged
                loop = nil
                return
            } catch {
                failures += 1
                if isRejectedCertificate(error) {
                    unanswered += 1 // the stick said so in the handshake: the same as hanging up
                } else {
                    unanswered = 0
                    if failures % 2 == 0 && !statusOnly { await rediscover(tv) } // the TV's address may have changed
                }
            }
            currentAttempt = nil
            if Task.isCancelled { return }
            connection = nil
            tvState = TvState()
            link = unanswered >= unansweredLimit ? .pairAgain : .retrying
            let deadline = Date().addingTimeInterval(Double(wait) / 1000)
            while Date() < deadline && !retryRequested && !Task.isCancelled { try? await Task.sleep(nanoseconds: 100_000_000) }
            retryRequested = false
            wait = min(wait * 2, 8000)
        }
    }

    /// Looks for the paired TV by its Bonjour name; remembers a new address.
    private func rediscover(_ tv: PairedTv) async {
        let search = Task { () -> FoundTv? in
            for await list in discoverTvs() {
                if let match = list.first(where: { $0.name == tv.name }) { return match }
            }
            return nil
        }
        let timeout = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            search.cancel()
        }
        let found = await search.value
        timeout.cancel()
        // The loop may have been stopped meanwhile (another TV chosen): then this TV must not become the active one.
        guard !Task.isCancelled, let found, found.host != tv.host else { return }
        var moved = tv
        moved.host = found.host
        saveTvs(tvs.map { $0.name == tv.name ? moved : $0 }, active: moved)
    }

    /// Called when the user taps the status: retry right now instead of waiting.
    func retry() {
        if demo || link == .pinChanged { return }
        retryRequested = true
        reconnect()
    }

    // MARK: - sending

    private func withConnection(_ action: (RemoteConnection) throws -> Void) {
        guard let conn = connection else {
            retry() // a press while disconnected wakes the reconnect loop
            return
        }
        try? action(conn) // a closed connection is noticed by the loop, which reconnects
    }

    func press(_ keyCode: Int, _ direction: Direction = .short) {
        if ampKey(keyCode, direction) { return }
        if tvRemoteKey(keyCode, direction) { return }
        if demo {
            if direction != .endLong { DemoLog.shared.keys.append("\(keyCode)") }
            return
        }
        if audioKey(keyCode, direction) { return }
        withConnection { try $0.send(key: keyCode, direction) }
    }

    /// The user edited the keyboard field from `old` to `new`; mirror that on the TV.
    func typed(old: String, new: String) {
        let edit = textEdit(old: old, new: new)
        if demo { DemoLog.shared.keys.append("text:\(edit.deletes):\(edit.insert)"); return }
        withConnection { conn in
            for _ in 0..<edit.deletes { try conn.send(key: Key.del) }
            try conn.sendText(edit.insert)
        }
    }

    func launch(_ link: String) {
        if demo { DemoLog.shared.keys.append("launch:\(link)"); return }
        if let code = keyCode(link) {
            press(code)
            return
        }
        if let app = dialApp(link), let tv = paired {
            // Not an app link: the stick starts these through its DIAL service (Netflix ignores app links).
            Task { await startDialApp(host: tv.host, app: app) }
            return
        }
        withConnection { try $0.launch(link) }
    }

    // MARK: - voice

    /// The mic button went down: open a voice session on the TV and stream the microphone.
    func startVoice() {
        if demo { DemoLog.shared.keys.append("voice"); return }
        guard let conn = connection else {
            retry()
            return
        }
        guard !voiceHeld else { return }
        voiceHeld = true
        voice = .starting
        Task { [self] in
            let granted = await requestMicrophone()
            guard granted, voiceHeld else {
                voiceHeld = false
                voice = granted ? .idle : .unavailable
                return
            }
            let before = conn.state.voiceBegins
            try? conn.send(key: Key.search) // the TV answers by opening a voice session
            var session: Int?
            for _ in 0..<125 { // up to 2.5 s
                if conn.state.voiceBegins != before { session = conn.state.voiceSession; break }
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
            guard let session else {
                voiceHeld = false
                voice = .unavailable
                return
            }
            do {
                try conn.voiceBegin(session)
                let streamer = VoiceStreamer(connection: conn, session: session)
                try streamer.start()
                voiceStreamer = streamer
                voice = .listening
                if !voiceHeld { stopVoice() } // released while the session was opening
            } catch {
                voiceHeld = false
                voice = .unavailable
            }
        }
    }

    /// The mic button went up.
    func stopVoice() {
        voiceHeld = false
        voiceStreamer?.stop()
        voiceStreamer = nil
        if voice != .unavailable { voice = .idle }
    }

    private func requestMicrophone() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioSession.sharedInstance().requestRecordPermission { continuation.resume(returning: $0) }
        }
    }

    // MARK: - settings and apps

    func updateSettings(_ change: (inout RemoteSettings) -> Void) {
        var next = settings
        change(&next)
        settings = next
        store.remote = next
    }

    private func saveApps(_ list: [AppShortcut]) {
        apps = list
        store.apps = list
    }

    /// An imported setup (Home Hub's sharing, docs/SHARING.md) wrote the shared TV settings: show what they hold now.
    func reloadShared() {
        settings = store.remote
        apps = store.apps
        audioTv = store.volumeTv
    }

    func addApp(_ app: AppShortcut) { saveApps(apps + [app]) }
    func resetApps() { saveApps(defaultApps) }
    func removeApp(at index: Int) { saveApps(apps.enumerated().filter { $0.offset != index }.map(\.element)) }

    func moveApp(from index: Int, to target: Int) {
        guard apps.indices.contains(index), apps.indices.contains(target) else { return }
        var list = apps
        list.insert(list.remove(at: index), at: target)
        saveApps(list)
    }

    // MARK: - the TV's own volume and power

    /// Home Hub: the Hisense TV's own remote (`TvViewModel`), set by the app. Once this phone is paired with the TV,
    /// volume and mute go there and the UPnP volume below is not used at all: every UPnP request makes the TV ask on
    /// screen whether the phone may control it (the user's report, 2026-12-12).
    weak var tvRemote: TvRemoteKeys?

    /// The volume keys belong to the TV's own remote (Settings > TV shows it too).
    var tvRemoteTakesVolume: Bool { settings.tvVolume && tvRemote?.remotePaired == true }

    /// Home Hub: the amplifier's volume keys (the IR Bridge), set by the app.
    weak var amp: AmpVolume?

    /// The volume keys belong to the amplifier: the setting is on and the IR Bridge is set up.
    var ampTakesVolume: Bool { settings.ampVolume && amp?.ampReady == true }

    /// Volume and mute for the amplifier; true when it took the key.
    private func ampKey(_ code: Int, _ direction: Direction) -> Bool {
        guard let amp, code == Key.volumeUp || code == Key.volumeDown || code == Key.volumeMute, ampTakesVolume else { return false }
        let send: (Bool) -> Void = { repeated in
            if code == Key.volumeMute { amp.ampMute() } else { amp.ampVolume(up: code == Key.volumeUp, repeated: repeated) }
        }
        switch direction {
        case .short:
            send(false)
        case .startLong:
            ramp?.cancel()
            send(false)
            // A held volume key keeps stepping, like a key held on a remote; mute is one press.
            if code != Key.volumeMute {
                ramp = Task {
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    while !Task.isCancelled {
                        send(true)
                        try? await Task.sleep(nanoseconds: 150_000_000)
                    }
                }
            }
        case .endLong:
            ramp?.cancel()
        }
        return true
    }

    /// Volume and mute for the TV's own remote; true when it took the key (also while it is not connected).
    private func tvRemoteKey(_ code: Int, _ direction: Direction) -> Bool {
        guard let remote = tvRemote, code == Key.volumeUp || code == Key.volumeDown || code == Key.volumeMute else { return false }
        guard tvRemoteTakesVolume else { return false }
        let send: () -> Void = {
            if code == Key.volumeMute { _ = remote.mute() } else { _ = remote.volume(up: code == Key.volumeUp) }
        }
        switch direction {
        case .short:
            send()
        case .startLong:
            ramp?.cancel()
            send()
            // A held volume key keeps stepping, like a key held on a remote; mute is one press.
            if code != Key.volumeMute {
                ramp = Task {
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    while !Task.isCancelled {
                        send()
                        try? await Task.sleep(nanoseconds: 150_000_000)
                    }
                }
            }
        case .endLong:
            ramp?.cancel()
        }
        return true
    }

    /// Polls the TV's volume while a page with the remote is visible; nil while it does not answer (off, or another network).
    private func startAudio() {
        guard audioLoop == nil else { return }
        audioLoop = Task { [self] in
            while !Task.isCancelled {
                guard let tv = audioTv, tv.hasRenderer, settings.tvVolume, !tvRemoteTakesVolume, !ampTakesVolume else {
                    audio = nil
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    continue
                }
                var wait: UInt64 = 2_500_000_000
                do {
                    let now = try await AudioClient(tv: tv).read()
                    // A reading taken just before our own change would flicker the display back.
                    if Date().timeIntervalSince(lastAudioSet) > 1.5 { audio = now }
                } catch is CancellationError {
                    return
                } catch {
                    audio = nil
                    wait = 1_500_000_000
                }
                try? await Task.sleep(nanoseconds: wait)
            }
        }
    }

    /// Settings > TV shows the TV's answer too: it reads the volume while shown, without the stick's connection.
    func showAudioStatus(_ shown: Bool) {
        if demo { return }
        if shown { startAudio() } else if !visible { stopAudio() }
    }

    private func stopAudio() {
        ramp?.cancel()
        audioLoop?.cancel()
        audioLoop = nil
        audio = nil
    }

    /// Volume and mute go to the TV when it answers; else they stay keys for the stick (HDMI-CEC).
    /// Returns true when the key was handled here.
    private func audioKey(_ code: Int, _ direction: Direction) -> Bool {
        guard audioTv != nil, settings.tvVolume, audio != nil else { return false }
        switch code {
        case Key.volumeUp, Key.volumeDown:
            let step = code == Key.volumeUp ? 1 : -1
            switch direction {
            case .short:
                nudgeVolume(step)
            case .startLong:
                ramp?.cancel()
                ramp = Task { [self] in
                    nudgeVolume(step)
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    while !Task.isCancelled {
                        nudgeVolume(step)
                        try? await Task.sleep(nanoseconds: 120_000_000)
                    }
                }
            case .endLong:
                ramp?.cancel()
            }
        case Key.volumeMute:
            if direction != .endLong { toggleTvMute() }
        default:
            return false
        }
        return true
    }

    private func enqueueAudio(_ work: @escaping () async -> Void) { audioSends.enqueue(work) }

    private func nudgeVolume(_ step: Int) {
        guard let tv = audioTv, let current = audio else { return }
        let next = min(max(current.level + step, 0), 100)
        guard next != current.level else { return }
        lastAudioSet = Date()
        audio = TvAudio(level: next, muted: current.muted)
        enqueueAudio { [weak self] in
            do { try await AudioClient(tv: tv).setVolume(next) } catch { await MainActor.run { self?.audio = nil } }
        }
    }

    private func toggleTvMute() {
        guard let tv = audioTv, let current = audio else { return }
        lastAudioSet = Date()
        audio = TvAudio(level: current.level, muted: !current.muted)
        enqueueAudio { [weak self] in
            do { try await AudioClient(tv: tv).setMute(!current.muted) } catch { await MainActor.run { self?.audio = nil } }
        }
    }

    /// Chooses the TV for volume (and the address to wake); nil forgets it.
    func setAudioTv(_ tv: AudioTv?) {
        audioTv = tv
        audio = nil
        store.volumeTv = tv
    }

    /// Sets the TV's MAC address for Wake-on-LAN; an empty text clears it.
    func setWakeAddress(_ text: String) {
        guard var tv = audioTv else { return }
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        tv.mac = trimmed.isEmpty ? nil : trimmed
        setAudioTv(tv)
    }

    /// Switches the TV on from standby with a Wake-on-LAN packet. False when there is no address to wake.
    func wakeTv() -> Bool {
        guard let tv = audioTv, let mac = tv.mac.flatMap(Wol.parseMac) else { return false }
        if demo { DemoLog.shared.keys.append("wake"); return true }
        let network = LocalNetwork.current()
        Task.detached {
            // Only LAN targets (AGENTS.md): the limited broadcast never leaves the network; the network's own
            // broadcast and the TV's address (also a name) are checked like every other connection.
            var targets = ["255.255.255.255"]
            if let b = network?.broadcast, let bytes = parseIpLiteral(b), isLanAddress(bytes) { targets.append(b) }
            if let address = try? await LanHttp.resolveLan(tv.host), !targets.contains(address) { targets.append(address) }
            WakeOnLan.send(mac: mac, targets: targets)
        }
        return true
    }

    // MARK: - pairing

    func startPairing(_ tv: FoundTv, wrongCode: Bool = false) {
        pairingSession?.close()
        pairing = .starting(tv)
        let session = PairingSession(host: tv.host)
        pairingSession = session
        Task { [self] in
            do {
                try await session.start()
                // Cancelled or started again meanwhile: this session's answer no longer matters.
                guard pairingSession === session else { return }
                pairing = .waitingForCode(tv, wrongCode: wrongCode)
            } catch {
                session.close()
                guard pairingSession === session else { return }
                pairing = .failed((error as? LocalizedError)?.errorDescription ?? "Could not reach the TV")
            }
        }
    }

    func submitCode(_ code: String) {
        guard case let .waitingForCode(tv, _) = pairing, let session = pairingSession else { return }
        Task { [self] in
            let ok = (try? await session.finish(code: code)) ?? false
            guard pairingSession === session else { return } // cancelled meanwhile
            if ok, let pin = session.serverPin {
                let found = PairedTv(name: tv.name, host: tv.host, pin: pin)
                pairingSession = nil
                pairing = .none
                addingTv = false
                // Pairing a TV again replaces its entry; a new one is added and becomes active.
                stopConnection()
                saveTvs(tvs.filter { $0.name != found.name } + [found], active: found)
                reconnect()
            } else {
                // The TV closes the session after a bad code: start over, it shows a fresh one.
                session.close()
                startPairing(tv, wrongCode: true)
            }
        }
    }

    func cancelPairing() {
        pairingSession?.close()
        pairingSession = nil
        pairing = .none
    }

    /// Opens the "find a TV" screen on top of the TVs already paired.
    func beginAddTv() { addingTv = true }
    func cancelAddTv() { addingTv = false }

    /// Makes `tv` the one the remote controls.
    func selectTv(_ tv: PairedTv) {
        guard tv != paired else { return }
        stopConnection()
        saveTvs(tvs, active: tv)
        reconnect()
    }

    /// Forgets a TV. Only the TV's entry goes: settings and app shortcuts stay.
    func forgetTv(_ tv: PairedTv) {
        let rest = tvs.filter { $0.name != tv.name }
        let wasActive = paired?.name == tv.name
        if wasActive { stopConnection() }
        saveTvs(rest, active: wasActive ? rest.first : paired)
        if wasActive && !rest.isEmpty { reconnect() }
    }

    /// Closes the connection and stops reconnecting, without touching what is paired.
    private func stopConnection() {
        stopVoice()
        loop?.cancel()
        loop = nil
        connection?.close()
        connection = nil
        currentAttempt = nil
        tvState = TvState()
        link = .idle
    }

    // MARK: - actions (Actions.swift)

    /// An action's "stick on/off": connects if needed (the page with the action is open), then presses power only
    /// when the stick reports the other state; when it reports none, sends the one-way wake or sleep key.
    func stickPower(_ on: Bool) async -> String? {
        if demo { DemoLog.shared.keys.append(on ? "stick_on" : "stick_off"); return nil }
        guard paired != nil else { return "no stick paired" }
        if link != .connected {
            retry()
            let deadline = Date().addingTimeInterval(10)
            while link != .connected && link != .pinChanged && Date() < deadline { try? await Task.sleep(nanoseconds: 100_000_000) }
            if link != .connected { return "can't reach the stick" }
        }
        let deadline = Date().addingTimeInterval(2)
        while tvState.on == nil && Date() < deadline { try? await Task.sleep(nanoseconds: 100_000_000) }
        let now = tvState.on
        if now == on { return nil }
        press(now != nil ? Key.power : on ? Key.wakeup : Key.sleep)
        return nil
    }
}
