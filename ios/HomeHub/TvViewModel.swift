import Foundation
import Network
import SwiftUI
import HomeHubCore

/// The connection to the Hisense TV, for the status line.
enum TvLink {
    case idle, connecting, connected, retrying
    /// The TV refused the stored token, or it ran out.
    case pairAgain
    /// Another certificate answers at the TV's address than the one it was paired with.
    case certificateChanged
}

enum TvPairingUi: Equatable {
    case none
    case starting
    /// The TV shows a 4-digit PIN; `wrong`: the last one was refused or came too late, the TV shows a new one.
    case waitingForPin(wrong: Bool)
    case finishing
    case failed(String)
}

/// What the TV last reported on one connection, kept by the session's reader (messages arrive there in order) and
/// shown by the view model on the main actor.
private final class TvStateBox: @unchecked Sendable {
    private let lock = NSLock()
    private var state = VidaaTvState()

    var value: VidaaTvState { lock.locked { state } }

    func apply(_ topic: String, _ payload: String) {
        lock.locked { state = state.apply(topic: topic, payload: payload) }
    }
}

/// The TV's answers while pairing: whether it took the PIN, and the tokens it issued. Each keeps its first value.
private final class PairingAnswers: @unchecked Sendable {
    private let lock = NSLock()
    private var pin: Bool?
    private var token: VidaaToken?

    func reset() {
        lock.locked {
            pin = nil
            token = nil
        }
    }

    func heard(_ topic: String, _ payload: String, now: Int64) {
        let accepted = vidaaPinAccepted(topic: topic, payload: payload)
        let issued = vidaaToken(topic: topic, payload: payload, now: now)
        lock.locked {
            if pin == nil { pin = accepted }
            if token == nil { token = issued }
        }
    }

    /// The answer to the PIN, nil when none came in `seconds` (or the wait was cancelled).
    func pinAnswer(_ seconds: TimeInterval) async -> Bool? { await wait(seconds) { self.lock.locked { self.pin } } }

    func tokenAnswer(_ seconds: TimeInterval) async -> VidaaToken? { await wait(seconds) { self.lock.locked { self.token } } }

    private func wait<T>(_ seconds: TimeInterval, _ read: () -> T?) async -> T? {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline && !Task.isCancelled {
            if let value = read() { return value }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return Task.isCancelled ? nil : read()
    }
}

/// The TV page's view model (Android's ui/TvViewModel.kt): the Hisense TV over its own remote protocol (Vidaa.swift,
/// docs/PROTOCOLS.md). Built like tv-remote's `RemoteViewModel` for the stick: connected while a page with the TV's
/// keys is visible, pairing only on the user's action, the TV pinned to the certificate it paired with. The TV's
/// address is the one from Settings > TV; the client certificate is imported there and, like the pairing, kept in
/// `SecretStore` (the Keychain).
@MainActor
final class TvViewModel: ObservableObject, TvRemoteKeys, TvTargets {
    private let store = Store.app
    private let secrets = SecretStore.app
    /// Demo mode: a made-up TV that is paired and connected, nothing sent over the network.
    private let demo = Demo.enabled

    private var identity: VidaaIdentity?
    private var pairing: VidaaPairing?

    /// One line about the imported certificate (its name and end date); nil when none is imported.
    @Published private(set) var certificate: String? = nil
    @Published private(set) var paired: Bool
    @Published private(set) var link: TvLink = .idle
    /// What the TV last reported; empty while not connected.
    @Published private(set) var state = VidaaTvState()
    /// The inputs the TV last listed, kept while the app runs (not cleared on disconnect): the step editor's choice.
    @Published private(set) var sources: [VidaaSource] = []
    @Published private(set) var pairingUi: TvPairingUi = .none

    private var session: VidaaSession?
    private var stateBox: TvStateBox?
    private var visible = false
    private var loop: Task<Void, Never>?
    private var loopId = 0
    private var retryRequested = false

    init() {
        if demo {
            // Made up: no certificate and no pairing exist in demo mode.
            let setup = Demo.hisenseScreen == "setup"
            certificate = "Demo certificate · valid until 2030-01-01"
            paired = !setup
            if Demo.hisenseScreen == "pairing" { pairingUi = .waitingForPin(wrong: false) }
            if !setup {
                link = .connected
                state = Demo.hisenseState
                sources = state.sources
            }
            return
        }
        identity = secrets.vidaaIdentity
        pairing = secrets.vidaaPairing
        certificate = identity.flatMap(vidaaCertificateLine)
        paired = pairing != nil
    }

    /// The Android TV page sends its volume keys here once this is true (TV/RemoteViewModel).
    var remotePaired: Bool { paired && (demo ? certificate != nil : identity != nil) }

    func volume(up: Bool) -> Bool { press(up ? .volumeUp : .volumeDown) }

    func mute() -> Bool { press(.mute) }

    private func now() -> Int64 { Int64(Date().timeIntervalSince1970) }

    // MARK: - certificate (Settings > TV)

    /// Takes the certificate and key from PEM `text` (the user's file); nil when stored, else why not.
    func importCertificate(_ text: String) -> String? {
        if demo { return nil }
        do {
            let imported = try VidaaIdentity.fromPem(text)
            _ = try VidaaTls(imported) // checks that both can be read and belong together
            secrets.vidaaIdentity = imported
            identity = imported
            certificate = vidaaCertificateLine(imported)
            reconnect()
            return nil
        } catch let e as VidaaError {
            return e.message
        } catch {
            return "The certificate cannot be used."
        }
    }

    func removeCertificate() {
        stopConnection()
        identity = nil
        certificate = nil
        if demo { return }
        secrets.vidaaIdentity = nil
        VidaaKeychain.remove()
    }

    // MARK: - connection

    private func reconnect() {
        if visible { onForeground() }
    }

    /// A page with the TV's keys is on screen: keep a connection, reconnecting when it drops.
    func onForeground() {
        guard !demo else { return }
        visible = true
        guard loop == nil, pairing != nil, identity != nil else { return }
        guard pairingUi == .none else { return } // the pairing owns the connection meanwhile
        loopId += 1
        let id = loopId
        loop = Task { [self] in
            let end = await connectionLoop()
            // A loop that was stopped (and maybe replaced by a newer one) leaves the state alone.
            guard !Task.isCancelled, loopId == id else { return }
            loop = nil
            if let end { link = end }
        }
    }

    /// The pages that show the TV's keys right now. A set, not a flag: when one such page replaces another (the
    /// switch key), SwiftUI may show the new one before the old one is gone.
    private var pages = Set<UUID>()

    func pageShown(_ id: UUID, appActive: Bool) {
        pages.insert(id)
        if appActive { onForeground() }
    }

    func pageHidden(_ id: UUID) {
        if pages.remove(id) != nil && pages.isEmpty { onBackground() }
    }

    /// That page or the app left the screen: close the connection.
    func onBackground() {
        guard !demo else { return }
        visible = false
        stopConnection()
    }

    /// Runs until it is cancelled or cannot go on; returns the link state to show in that case.
    private func connectionLoop() async -> TvLink? {
        var wait: UInt64 = 500
        var failures = 0
        while !Task.isCancelled {
            guard let tv = store.volumeTv, let identity, let pairing else { return nil }
            let tokenState = pairing.tokenState(now: now())
            if tokenState == .expired { return .pairAgain }
            link = failures == 0 ? .connecting : .retrying
            let closed = OneShot()
            do {
                let refresh = tokenState == .refresh
                let login = VidaaLogin(clientId: pairing.clientId, username: pairing.username, password: refresh ? pairing.token.refresh : pairing.token.access)
                let s = try await openSession(identity, tv.host, pairing.pin, login) { closed.fire() }
                if Task.isCancelled {
                    s.close()
                    return nil
                }
                session = s
                if refresh { try s.publish(s.topics.getToken, VidaaTopics.tokenPayload(pairing.token.refresh)) }
                // The TV sends its last state by itself; ask anyway, and for what it does not send unasked.
                try s.publish(s.topics.getState, "")
                try s.publish(s.topics.sourceList, "")
                try s.publish(s.topics.getVolume, "")
                link = .connected
                failures = 0
                wait = 500
                await closed.wait()
            } catch is CancellationError {
                return nil
            } catch is VidaaRefusedError {
                // The token is not the TV's any more (reset, or paired too long ago): only pairing helps.
                return Task.isCancelled ? nil : .pairAgain
            } catch is PinMismatchError {
                return Task.isCancelled ? nil : .certificateChanged
            } catch {
                failures += 1
            }
            if Task.isCancelled { return nil }
            session = nil
            stateBox = nil
            state = VidaaTvState()
            link = .retrying
            let deadline = Date().addingTimeInterval(Double(wait) / 1000)
            while Date() < deadline && !retryRequested && !Task.isCancelled { try? await Task.sleep(nanoseconds: 100_000_000) }
            retryRequested = false
            wait = min(wait * 2, 8000)
        }
        return nil
    }

    /// Connects and logs in. The TV's messages are applied by the session's reader, in order; new tokens are stored,
    /// everything else is state.
    private func openSession(_ identity: VidaaIdentity, _ host: String, _ pin: String, _ login: VidaaLogin,
                             onClosed: @escaping () -> Void) async throws -> VidaaSession {
        let opened = try await openVidaaLink(identity: identity, host: host, pin: pin)
        // Stopped meanwhile: a newer loop may own the state box already.
        if Task.isCancelled {
            opened.connection.close()
            throw CancellationError()
        }
        let box = TvStateBox()
        stateBox = box
        return try await VidaaSession.open(link: opened.connection, login: login, onMessage: { [weak self] topic, payload in
            let now = Int64(Date().timeIntervalSince1970)
            if let token = vidaaToken(topic: topic, payload: payload, now: now) {
                Task { @MainActor in self?.saveToken(token, from: box) }
                return
            }
            box.apply(topic, payload)
            Task { @MainActor in self?.show(box) }
        }, onClosed: onClosed)
    }

    /// Shows what `box` holds now, unless its connection is not the current one any more.
    private func show(_ box: TvStateBox) {
        guard stateBox === box else { return }
        state = box.value
        if !state.sources.isEmpty { sources = state.sources }
    }

    private func saveToken(_ token: VidaaToken, from box: TvStateBox) {
        guard stateBox === box, var next = pairing else { return }
        next.token = token
        savePairing(next)
    }

    private func savePairing(_ next: VidaaPairing?) {
        secrets.vidaaPairing = next
        pairing = next
        paired = next != nil
    }

    /// The status was tapped: retry now instead of waiting.
    func retry() {
        if demo || link == .pairAgain || link == .certificateChanged { return }
        retryRequested = true
        reconnect()
    }

    private func stopConnection() {
        if demo { return }
        loop?.cancel()
        loop = nil
        session?.close()
        session = nil
        stateBox = nil
        state = VidaaTvState()
        link = .idle
    }

    // MARK: - sending

    /// The session queues what it sends in the order of the calls, so keys reach the TV in the order they were pressed.
    private func send(_ action: (VidaaSession) throws -> Void) -> Bool {
        guard let s = session else {
            retry() // a press while disconnected wakes the reconnect loop
            return false
        }
        try? action(s) // the session closed itself; the loop reconnects
        return true
    }

    /// The amplifier's volume keys (the IR Bridge), set by the app; used when Settings > TV says so.
    weak var amp: AmpVolume?
    private var lastAmpPress = Date.distantPast

    /// The volume keys belong to the amplifier: the setting is on and the IR Bridge is set up.
    var ampTakesVolume: Bool { store.remote.ampVolume && amp?.ampReady == true }

    /// What the page shows: while the volume keys go to the amplifier, no level and no mute state (the amplifier
    /// reports nothing, and the TV's own numbers would be about a volume the keys do not change).
    var shownState: VidaaTvState {
        guard ampTakesVolume else { return state }
        var shown = state
        shown.volume = nil
        shown.muted = nil
        return shown
    }

    /// Sends one key; false when the TV is not connected (nothing was sent).
    @discardableResult
    func press(_ key: VidaaKey) -> Bool {
        if key == .volumeUp || key == .volumeDown || key == .mute, ampTakesVolume, let amp {
            // A held key repeats quickly; a repeat is dropped while a press is still on its way to the bridge.
            let now = Date()
            let repeated = now.timeIntervalSince(lastAmpPress) < 0.25
            lastAmpPress = now
            if key == .mute { amp.ampMute() } else { amp.ampVolume(up: key == .volumeUp, repeated: repeated) }
            return true
        }
        if demo { return demoPress(key) }
        let sent = send { try $0.publish($0.topics.sendKey, key.code) }
        // The TV broadcasts a new level by itself; the mute state is read back (AGENTS.md: show real state).
        if sent && key == .mute {
            Task { [self] in
                try? await Task.sleep(nanoseconds: 400_000_000)
                _ = send { try $0.publish($0.topics.getVolume, "") }
            }
        }
        return sent
    }

    /// Switches to the input with the TV's own id `sourceId`; the page shows it once the TV reports the switch.
    @discardableResult
    func selectSource(_ sourceId: String) -> Bool {
        if demo { return demoSelect(sourceId) }
        return send { try $0.publish($0.topics.changeSource, VidaaTopics.sourcePayload(sourceId)) }
    }

    // MARK: - actions (Actions.swift)

    /// Waits up to `seconds` for the connection (the page with the action is open, so the loop runs).
    private func awaitConnected(_ seconds: TimeInterval) async -> Bool {
        if link != .connected {
            retry()
            let deadline = Date().addingTimeInterval(seconds)
            while link != .connected && link != .pairAgain && link != .certificateChanged && Date() < deadline {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        return link == .connected
    }

    /// Waits up to `seconds` until the TV's reported power state satisfies `wanted`; the state then, else nil.
    private func awaitPower(_ seconds: TimeInterval, _ wanted: (Bool?) -> Bool) async -> Bool? {
        let deadline = Date().addingTimeInterval(seconds)
        while !wanted(state.on) && Date() < deadline { try? await Task.sleep(nanoseconds: 100_000_000) }
        return wanted(state.on) ? state.on : nil
    }

    /// Power only when the TV reports the other state: the key toggles.
    func tvPower(_ on: Bool) async -> String? {
        if !remotePaired { return "TV not paired" }
        // A TV in deep standby never answers: "on" gives up quickly so that Wake-on-LAN can go out.
        if !(await awaitConnected(on ? 3 : 5)) { return on ? "can't reach the TV" : "can't reach the TV (already off?)" }
        guard let now = await awaitPower(2, { $0 != nil }) else { return "the TV did not say whether it is on" }
        if now == on { return nil }
        return press(.power) ? nil : "can't reach the TV"
    }

    /// Waits for a TV that is just coming on (about 4 s from standby, longer after Wake-on-LAN).
    func tvInput(_ sourceId: String) async -> String? {
        if !remotePaired { return "TV not paired" }
        if !(await awaitConnected(20)) { return "can't reach the TV" }
        if await awaitPower(10, { $0 == true }) == nil { return "the TV is not on" }
        return selectSource(sourceId) ? nil : "can't reach the TV"
    }

    func tvKey(_ code: String) async -> String? {
        if !remotePaired { return "TV not paired" }
        if !(await awaitConnected(10)) { return "can't reach the TV" }
        if demo {
            if let key = VidaaKey(rawValue: code) { return demoPress(key) ? nil : "can't reach the TV" }
            DemoLog.shared.keys.append(code)
            return nil
        }
        return send { try $0.publish($0.topics.sendKey, code) } ? nil : "can't reach the TV"
    }

    // MARK: - demo mode (made-up TV: what a real one would report back)

    private func demoPress(_ key: VidaaKey) -> Bool {
        guard link == .connected else { return false }
        DemoLog.shared.keys.append(key.code)
        switch key {
        case .power: state.on = state.on == false
        case .volumeUp: state.volume = min((state.volume ?? 0) + 1, 100)
        case .volumeDown: state.volume = max((state.volume ?? 0) - 1, 0)
        case .mute: state.muted = state.muted != true
        default: break
        }
        return true
    }

    private func demoSelect(_ sourceId: String) -> Bool {
        guard link == .connected else { return false }
        DemoLog.shared.keys.append("source:" + sourceId)
        if let source = state.sources.first(where: { $0.id == sourceId }) {
            state.on = true
            state.sourceId = source.id
            state.showing = source.label
        }
        return true
    }

    // MARK: - pairing

    private var pairJob: Task<Void, Never>?
    private var pairingSession: VidaaSession?
    private var pairingLogin: VidaaLogin?
    private var pairingPin: String?
    private let answers = PairingAnswers()

    /// The user asked to pair: connect with a fresh login and ask the TV to show its PIN.
    func startPairing() {
        if demo || pairingUi == .starting || pairingUi == .finishing { return }
        stopConnection()
        pairJob?.cancel()
        closePairing()
        pairingUi = .starting
        pairJob = Task { [self] in
            let next = await beginPairing()
            if !Task.isCancelled { pairingUi = next }
        }
    }

    private func beginPairing() async -> TvPairingUi {
        guard let tv = store.volumeTv else { return .failed("Choose the TV in Settings > TV first.") }
        guard let identity else { return .failed("Import the TV's certificate in Settings > TV first.") }
        do {
            // The protocol version decides the login scheme; when the TV does not say, all are tried.
            let description = try? await LanHttp(port: UInt16(VIDAA_INFO_PORT)).get(tv.host, VIDAA_INFO_PATH)
            let version = description.flatMap(vidaaProtocol)
            // An id of this phone's own, so two phones never share a session; a TV that refuses it gets its own
            // MAC address as the id (the one way that was tried on a real TV, 2026-12-12).
            var clients = [newVidaaClient { Int64.random(in: Int64.min...Int64.max) }]
            if let mac = tv.mac.flatMap(vidaaMac) { clients.append(mac) }
            for client in clients {
                for auth in vidaaAuthOrder(version) {
                    if let ui = try await tryPairingLogin(identity, tv.host, vidaaLogin(client: client, time: now(), auth: auth)) { return ui }
                }
            }
            return .failed("The TV refused the login.")
        } catch let e as VidaaError {
            return .failed(e.message)
        } catch is NotLanError {
            return .failed("The TV's address is not on your home network.")
        } catch let e as NWError {
            if case .tls = e { return .failed("The TV rejected the certificate.") }
            return .failed("Can't reach the TV. It must be on, on the same Wi-Fi.")
        } catch {
            return .failed("Can't reach the TV. It must be on, on the same Wi-Fi.")
        }
    }

    /// One login attempt for pairing; nil when the TV refused it (the next scheme or id is tried).
    private func tryPairingLogin(_ identity: VidaaIdentity, _ host: String, _ login: VidaaLogin) async throws -> TvPairingUi? {
        let opened = try await openVidaaLink(identity: identity, host: host, pin: nil)
        let answers = self.answers
        let s: VidaaSession
        do {
            s = try await VidaaSession.open(link: opened.connection, login: login, onMessage: { topic, payload in
                answers.heard(topic, payload, now: Int64(Date().timeIntervalSince1970))
            }, onClosed: { [weak self] in
                Task { @MainActor in self?.pairingClosed(login) }
            })
        } catch is VidaaRefusedError {
            return nil
        }
        if Task.isCancelled {
            s.close()
            return TvPairingUi.none
        }
        pairingLogin = login
        pairingPin = opened.pin
        pairingSession = s
        try s.publish(s.topics.connect, VidaaTopics.connectPayload)
        return .waitingForPin(wrong: false)
    }

    /// The TV hung up while the PIN was awaited.
    private func pairingClosed(_ login: VidaaLogin) {
        guard pairingLogin == login, case .waitingForPin = pairingUi else { return }
        pairingUi = .failed("The TV closed the connection. Try again.")
    }

    /// The PIN from the TV's screen. The TV's dialog closes after a few seconds, so this is sent at once.
    func submitPin(_ pin: String) {
        guard let s = pairingSession, let login = pairingLogin, let certificate = pairingPin,
              let payload = VidaaTopics.pinPayload(pin), case .waitingForPin = pairingUi else { return }
        pairingUi = .finishing
        pairJob = Task { [self] in
            let next = await finishPairing(s, login, certificate, payload)
            if Task.isCancelled { return }
            pairingUi = next
            if next == .none { reconnect() }
        }
    }

    private func finishPairing(_ s: VidaaSession, _ login: VidaaLogin, _ certificate: String, _ payload: String) async -> TvPairingUi {
        do {
            answers.reset()
            try s.publish(s.topics.authCode, payload)
            if await answers.pinAnswer(10) != true {
                // Wrong or too late: ask for a new PIN on the same connection.
                try s.publish(s.topics.connect, VidaaTopics.connectPayload)
                return .waitingForPin(wrong: true)
            }
            try s.publish(s.topics.getToken, VidaaTopics.tokenPayload(""))
            try s.publish(s.topics.authClose, "")
            guard let token = await answers.tokenAnswer(10) else {
                return .failed("The TV accepted the PIN but sent no token. Try again.")
            }
            if Task.isCancelled { return .none }
            savePairing(VidaaPairing(clientId: login.clientId, username: login.username, token: token, pin: certificate))
            closePairing()
            return .none
        } catch {
            return .failed("The TV closed the connection. Try again.")
        }
    }

    func cancelPairing() {
        pairJob?.cancel()
        closePairing()
        pairingUi = .none
        reconnect()
    }

    private func closePairing() {
        pairingLogin = nil
        pairingPin = nil
        pairingSession?.close()
        pairingSession = nil
    }

    /// Forgets the pairing on this phone (the TV keeps its own list of paired devices).
    func forget() {
        stopConnection()
        if demo {
            paired = false
            return
        }
        savePairing(nil)
    }
}
