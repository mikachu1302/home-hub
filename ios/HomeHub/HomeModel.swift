import Foundation
import SwiftUI
import UIKit
import Network
import HomeHubCore

/// One switchable output: a device channel with what the device last reported.
struct OutputUi: Identifiable, Equatable {
    let device: SavedDevice
    let channel: Int
    let name: String
    /// Blank when no room is set.
    let room: String
    let icon: OutputIcon
    let status: SwitchStatus?
    let config: SwitchConfig?
    let reachable: Bool
    let busy: Bool

    var key: String { outputKey(device.id, channel) }
    var id: String { key }
}

/// An action running or done on the custom page `pageId` (shown in its header); `done` with `failed` steps.
struct ActionRun: Equatable {
    let pageId: String
    let actionId: String
    let text: String
    let done: Bool
    var failed = false
}

/// What happened to the last IR key. "Sent" means the bridge accepted it; whether the amp or TV saw the light is
/// unknowable (IR is one-way). `ms` counts from the tap.
enum IrStatus: Equatable {
    case sending(IrKey)
    case sent(IrKey, ms: Int)
    case failed(IrKey, reason: String)

    var key: IrKey {
        switch self {
        case .sending(let k), .sent(let k, _), .failed(let k, _): return k
        }
    }
}

private struct ChannelKey: Hashable {
    let device: String
    let channel: Int
}

/// The app's state and actions, as Android's `HomeViewModel` (switches, menu, pages, IR, sharing, actions).
@MainActor
final class HomeModel: ObservableObject {
    private let store: Store
    private let secrets: SecretStore
    private let shelly = ShellyClient()
    private let bridge = IrBridgeClient()
    /// Demo mode: made-up devices in a store in memory, and nothing sent over the network.
    let demo = Demo.enabled

    @Published private(set) var devices: [SavedDevice]
    @Published private(set) var section: AppSection
    @Published private(set) var backHint = false
    @Published private(set) var discovering = false
    @Published private(set) var switchView: SwitchView
    @Published private(set) var switchLayout: SwitchLayout
    @Published private(set) var menuOrder: [String]
    @Published private(set) var menuNames: [String: String]
    /// Look and colours (a preference, docs/SHARING.md).
    @Published private(set) var appearance: Appearance
    /// The user's own pages (a preference), and the one that is open when `section` is `.page`.
    @Published private(set) var pages: [CustomPage]
    @Published private(set) var pageId: String
    /// The IR Bridge's address (blank = not set up) and its login (from the Keychain).
    @Published private(set) var irBridge: String
    @Published private(set) var bridgeLogin: BridgeLogin?
    /// The result of the last check (true = it works) and its text; nil = not checked since the last change.
    @Published private(set) var bridgeCheck: (ok: Bool, text: String)?
    @Published private(set) var checkingBridge = false
    @Published private var outputOrder: [String]
    @Published private var roomOrder: [String]
    /// A short message for the user (a failed command); cleared when shown.
    @Published var message: String?

    @Published private var statuses = [String: [SwitchStatus]]()
    @Published private var configs = [ChannelKey: SwitchConfig]()
    @Published private var unreachable = [String: Bool]()
    @Published private var busy = Set<ChannelKey>()

    /// A Settings page another page asked for and where back from it returns to; read once by Settings.
    @Published var settingsEntry: (page: SettingsPage, from: AppSection)?
    /// A custom page is in edit mode: theater mode is off meanwhile.
    @Published var pageEditing = false
    /// A received setup waiting for the user's confirmation.
    @Published private(set) var pendingImport: SharedSetup?
    /// The last IR key's fate, shown on the page that sent it.
    @Published private(set) var irStatus: IrStatus?
    /// The action running or last run, for the header of the page it belongs to.
    @Published private(set) var actionRun: ActionRun?
    /// The app icon the user picked (iOS only; "" = the default icon).
    @Published private(set) var appIcon: String

    private var pressesInFlight = 0
    /// One action at a time, also across page changes (which clear `actionRun`).
    private var actionRunning = false
    private let pathMonitor = NWPathMonitor()
    /// Inner back states (Android's BackHandler): the innermost runs first, see `goBack`.
    private var backHandlers = [(id: UUID, action: () -> Void)]()

    init(store: Store = .app, secrets: SecretStore = .app) {
        self.store = store
        self.secrets = secrets
        devices = store.devices
        outputOrder = store.outputOrder
        roomOrder = store.roomOrder
        irBridge = store.irBridge
        bridgeLogin = secrets.bridgeLogin
        pages = store.pages
        appearance = store.appearance
        switchView = store.switchView
        switchLayout = store.switchLayout
        menuOrder = store.menuOrder
        menuNames = store.menuNames
        // The store keeps Settings as the menu (the app never reopens on Settings); the demo may start there.
        section = Demo.enabled ? Demo.section : store.lastSection
        pageId = store.lastPage
        appIcon = store.appIcon
        if demo {
            statuses = Demo.statuses
            for d in devices { for ch in 0..<d.channels { configs[ChannelKey(device: d.id, channel: ch)] = Demo.config(ch) } }
        } else {
            // When the phone gets a network again (Wi-Fi back, VPN up), refresh at once.
            pathMonitor.pathUpdateHandler = { [weak self] path in
                guard path.status == .satisfied else { return }
                Task { @MainActor in await self?.refresh() }
            }
            pathMonitor.start(queue: DispatchQueue(label: "homehub.path"))
        }
    }

    // MARK: outputs

    /// True when devices are saved but none of them answered the last refresh (no Wi-Fi, VPN down, …).
    var allUnreachable: Bool { !devices.isEmpty && devices.allSatisfy { unreachable[$0.id] == true } }

    /// All outputs in the user's order.
    var outputs: [OutputUi] { sortByOrder(unsortedOutputs, { $0.key }, outputOrder) }

    /// The outputs grouped by room, rooms in the user's order.
    var roomGroups: [RoomGroup<OutputUi>] { groupByRoom(outputs, { $0.room }, roomOrder) }

    private var unsortedOutputs: [OutputUi] {
        devices.flatMap { d in
            (0..<max(d.channels, 0)).map { ch in
                let k = ChannelKey(device: d.id, channel: ch)
                return OutputUi(device: d, channel: ch, name: d.nameOf(ch), room: d.roomOf(ch), icon: d.iconOf(ch),
                                status: statuses[d.id]?.first { $0.channel == ch }, config: configs[k],
                                reachable: unreachable[d.id] != true, busy: busy.contains(k))
            }
        }
    }

    /// Rooms already used somewhere, offered when setting another output's room.
    var rooms: [String] { roomsInUse(devices) }

    // MARK: menu and pages

    /// The menu in the user's order: built-in sections and custom pages (`page:<id>`).
    var menu: [String] { menuIds(menuOrder, pages) }

    /// The open custom page, or nil (also when it was deleted, for example by an import).
    var page: CustomPage? { pages.first { $0.id == pageId } }

    func title(_ section: AppSection) -> String { sectionTitle(section, menuNames) }

    func menuTitle(_ id: String) -> String {
        if let p = pages.first(where: { pageMenuId($0) == id }) { return p.title }
        return AppSection(rawValue: id).map(title) ?? id
    }

    func moveMenu(_ from: Int, _ delta: Int) {
        menuOrder = moved(menu, from, delta)
        store.menuOrder = menuOrder
    }

    func openMenu(_ id: String) {
        if let p = pages.first(where: { pageMenuId($0) == id }) { openPage(p.id) } else if let s = AppSection(rawValue: id) { open(s) }
    }

    func openPage(_ id: String) {
        pageId = id
        store.lastPage = id
        open(.page)
    }

    /// Adds an empty page at the end of the menu and returns it.
    @discardableResult
    func newPage() -> CustomPage {
        let p = CustomPage(id: newPageId(pages) { UInt64.random(in: 0...UInt64.max) }, title: "My page")
        savePages(pages + [p])
        return p
    }

    func updatePage(_ page: CustomPage) { savePages(pages.map { $0.id == page.id ? page : $0 }) }

    func deletePage(_ id: String) {
        savePages(pages.filter { $0.id != id })
        menuOrder = menuOrder.filter { $0 != pagePrefix + id }
        store.menuOrder = menuOrder
        if section == .page && pageId == id { back() }
    }

    private func savePages(_ list: [CustomPage]) {
        pages = list
        store.pages = list
    }

    /// A blank name goes back to the default title.
    func renameSection(_ section: AppSection, _ name: String) {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { menuNames[section.rawValue] = nil } else { menuNames[section.rawValue] = t }
        store.menuNames = menuNames
    }

    func updateAppearance(_ change: (inout Appearance) -> Void) {
        change(&appearance)
        store.appearance = appearance
    }

    func showLayout(_ layout: SwitchLayout) {
        switchLayout = layout
        store.switchLayout = layout
    }

    func showView(_ view: SwitchView) {
        switchView = view
        store.switchView = view
    }

    /// iOS asks before every icon change, so the icon changes only when the user picks one (AGENTS.md).
    func pickIcon(_ name: String) {
        appIcon = name
        store.appIcon = name
        if !demo { LauncherIcon.apply(name) }
    }

    func open(_ target: AppSection) {
        // The IR send status belongs to the page the key was sent from: a new page starts without one.
        if target != section || target == .page {
            irStatus = nil
            actionRun = nil
        }
        section = target
        store.lastSection = target
        if target != .menu && !store.backHintShown {
            store.backHintShown = true
            backHint = true
        }
    }

    func back() { open(.menu) }

    /// Opens Settings at `page`; back from it returns to `from`.
    func openSettings(_ page: SettingsPage, from: AppSection) {
        settingsEntry = (page, from)
        open(.settings)
    }

    func hintShown() { backHint = false }

    /// While [id] is registered, back (the header's key, the edge swipe) runs [action] instead of going to the menu.
    func setBackHandler(_ id: UUID, _ action: @escaping () -> Void) {
        removeBackHandler(id)
        backHandlers.append((id, action))
    }

    func removeBackHandler(_ id: UUID) { backHandlers.removeAll { $0.id == id } }

    /// Back as Android's system back: the innermost open state first (an edit mode, a Settings page, pairing), else the
    /// menu.
    func goBack() {
        if let inner = backHandlers.last { inner.action() } else { back() }
    }

    // MARK: talking to the switches

    /// Reads every device's switches; `withConfig` also reads the timers. Unreachable devices are marked, not removed.
    func refresh(withConfig: Bool = false) async {
        if demo { return }
        let shelly = self.shelly
        await withTaskGroup(of: (String, [SwitchStatus]?, [Int: SwitchConfig]).self) { group in
            for d in devices {
                group.addTask {
                    guard let s = try? await shelly.switches(d.address) else { return (d.id, nil, [:]) }
                    var c = [Int: SwitchConfig]()
                    if withConfig { for ch in 0..<d.channels { c[ch] = try? await shelly.config(d.address, ch) } }
                    return (d.id, s, c)
                }
            }
            for await (id, s, c) in group {
                if let s {
                    statuses[id] = s
                    unreachable[id] = false
                    for (ch, config) in c { configs[ChannelKey(device: id, channel: ch)] = config }
                } else {
                    unreachable[id] = true
                }
            }
        }
    }

    /// Moves an output inside its room ("By room" view). The new overall order is the grouped order.
    func moveInRoom(_ room: String?, _ from: Int, _ delta: Int) {
        let groups = roomGroups.map { g in g.room == room ? RoomGroup(room: g.room, items: moved(g.items, from, delta)) : g }
        saveOutputOrder(groups.flatMap { $0.items.map(\.key) })
    }

    /// Moves an output in the flat list ("All" view).
    func moveInAll(_ from: Int, _ delta: Int) { saveOutputOrder(moved(outputs, from, delta).map(\.key)) }

    /// Moves a room; "Other" (no room) always stays last.
    func moveRoom(_ from: Int, _ delta: Int) {
        roomOrder = moved(roomGroups.compactMap(\.room), from, delta)
        store.roomOrder = roomOrder
    }

    private func saveOutputOrder(_ order: [String]) {
        outputOrder = order
        store.outputOrder = order
    }

    /// The "Try now" button.
    func retryNow() { Task { await refresh(withConfig: true) } }

    /// Switches an output to the opposite of what it last reported, then shows what the device reports now.
    func toggle(_ o: OutputUi) {
        let target = !(o.status?.on ?? false)
        let k = ChannelKey(device: o.device.id, channel: o.channel)
        guard !busy.contains(k) else { return }
        if demo {
            statuses[o.device.id] = (statuses[o.device.id] ?? []).map {
                $0.channel == o.channel ? SwitchStatus(channel: $0.channel, on: target, watts: target ? 7.6 : 0, voltage: $0.voltage) : $0
            }
            return
        }
        busy.insert(k)
        Task {
            defer { busy.remove(k) }
            do {
                try await shelly.set(o.device.address, o.channel, target)
                statuses[o.device.id] = try await shelly.switches(o.device.address)
                unreachable[o.device.id] = false
            } catch {
                unreachable[o.device.id] = true
                message = "Could not reach \(o.name)"
            }
        }
    }

    /// Saves name and room on this phone and the timers on the device, then reads the timers back.
    func save(_ o: OutputUi, name: String, room: String, icon: OutputIcon, config: SwitchConfig?) {
        // A room typed with other capitals or spaces joins the existing one.
        let r = room.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRoom = rooms.first { $0.lowercased() == r.lowercased() } ?? r
        devices = devices.map { d in
            d.id != o.device.id ? d : d.withPrefs(o.channel, OutputPrefs(name: name.trimmingCharacters(in: .whitespacesAndNewlines), room: cleanRoom, icon: icon.id))
        }
        store.devices = devices
        guard let config, config != o.config else { return }
        if demo { configs[ChannelKey(device: o.device.id, channel: o.channel)] = config; return }
        Task {
            do {
                try await shelly.setConfig(o.device.address, config)
                configs[ChannelKey(device: o.device.id, channel: o.channel)] = try await shelly.config(o.device.address, o.channel)
            } catch {
                message = "Timer not saved: \((error as? LocalizedError)?.errorDescription ?? "device not reachable")"
            }
        }
    }

    func discover() {
        guard !discovering else { return }
        discovering = true
        Task {
            defer { discovering = false }
            let found = demo ? [] : await findShellys()
            devices = mergeDevices(devices, found)
            store.devices = devices
            message = found.isEmpty
                ? "No Shelly found. On the home Wi-Fi, with local network access on?"
                : "Found \(found.count) Shelly devices"
            await refresh(withConfig: true)
        }
    }

    // MARK: sharing the setup (docs/SHARING.md)

    /// The link for the QR code with the parts the sender ticked; nil when nothing is ticked.
    func shareLink(household: Bool, preferences: Bool, passwords: Bool) -> String? {
        let secret = passwords ? bridgeLogin.map { Secrets(irBridge: $0) } : nil
        if !household && !preferences && secret == nil { return nil }
        return SetupShare.toLink(SharedSetup(household: household ? store.household : nil, preferences: preferences ? store.preferences : nil,
                                             secrets: secret))
    }

    /// A link from the camera, a messenger or the clipboard; parsed now, applied only after confirmation.
    func offerImport(_ link: String) {
        do {
            pendingImport = try SetupShare.fromLink(link)
        } catch {
            message = (error as? ShareError)?.message ?? "This is not a Home Hub setup link."
        }
    }

    func cancelImport() { pendingImport = nil }

    /// `takePreferences`: also use the sender's preferences (list view, menu, look and colours, pages, remote).
    func confirmImport(_ takePreferences: Bool) {
        guard let shared = pendingImport else { return }
        pendingImport = nil
        if takePreferences, let p = shared.preferences {
            store.preferences = p
            switchView = p.switchView
            menuOrder = p.menuOrder
            menuNames = p.menuNames
            appearance = p.appearance
            if let list = p.pages { pages = list } // a link from before custom pages keeps this phone's pages
            switchLayout = p.switchLayout
        }
        if let login = shared.secrets?.irBridge {
            secrets.bridgeLogin = login
            bridgeLogin = login
            bridgeCheck = nil
        }
        if let h = shared.household {
            let merged = SetupShare.merge(store.household, h)
            store.household = merged
            devices = merged.devices
            outputOrder = merged.outputOrder
            roomOrder = merged.roomOrder
            if merged.irBridge != irBridge { bridgeCheck = nil }
            irBridge = merged.irBridge
            Task { await refresh(withConfig: true) }
        }
        message = "Setup imported"
    }

    // MARK: IR Bridge (docs/PROTOCOLS.md)

    /// Saves address and login; a blank user removes the login.
    func saveBridge(address: String, user: String, password: String) {
        irBridge = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let u = user.trimmingCharacters(in: .whitespacesAndNewlines)
        bridgeLogin = u.isEmpty ? nil : BridgeLogin(user: u, password: password)
        store.irBridge = irBridge
        secrets.bridgeLogin = bridgeLogin
        bridgeCheck = nil
        if !irBridge.isEmpty { checkBridge() }
    }

    func checkBridge() { checkBridge(irBridge, bridgeLogin) }

    /// Checks typed values before saving them (the setup page).
    func checkBridge(address: String, user: String, password: String) {
        let u = user.trimmingCharacters(in: .whitespacesAndNewlines)
        checkBridge(address.trimmingCharacters(in: .whitespacesAndNewlines), u.isEmpty ? nil : BridgeLogin(user: u, password: password))
    }

    /// Reaches the bridge with the login and looks up one key; sends nothing to the amp.
    private func checkBridge(_ address: String, _ login: BridgeLogin?) {
        guard !checkingBridge else { return }
        guard !address.isEmpty else {
            bridgeCheck = (false, "Enter the bridge's address.")
            return
        }
        if demo { bridgeCheck = (true, "Connected. The login works."); return }
        checkingBridge = true
        bridgeCheck = nil
        Task {
            defer { checkingBridge = false }
            do {
                try await bridge.check(address, login, AmpKeys.volumeUp)
                bridgeCheck = (true, "Connected. The login works.")
            } catch let e as BridgeError {
                bridgeCheck = (false, e.message)
            } catch is NotLanError {
                bridgeCheck = (false, "\(address) is not an address on your home network.")
            } catch {
                bridgeCheck = (false, "Can't reach the bridge at \(address). Wi-Fi or VPN on?")
            }
        }
    }

    /// Sends one IR key. The amp reports nothing back, so a success shows only "sent"; a failure says why.
    /// `repeated`: a repeat while the key is held; dropped while a press is still on its way.
    /// `sayFailure`: also show a failure as a message (a key sent from a page without the IR status line: the TV pages'
    /// volume keys).
    func press(_ key: IrKey, repeated: Bool = false, sayFailure: Bool = false) {
        if irBridge.isEmpty || (repeated && pressesInFlight > 0) { return }
        let start = Date()
        // The result shows only on the page that sent the key (open() clears the status on a page change).
        let from = (section, pageId)
        irStatus = .sending(key)
        if demo {
            DemoLog.shared.keys.append(key.bridgeName)
            irStatus = .sent(key, ms: 42)
            return
        }
        pressesInFlight += 1
        Task {
            defer { pressesInFlight -= 1 }
            let status: IrStatus
            do {
                try await bridge.press(irBridge, bridgeLogin, key)
                status = .sent(key, ms: Int(Date().timeIntervalSince(start) * 1000))
            } catch let e as BridgeError {
                status = .failed(key, reason: e.message)
            } catch {
                status = .failed(key, reason: "the bridge did not answer (Wi-Fi, power or VPN?)")
            }
            if section == from.0 && pageId == from.1 {
                irStatus = status
                if case .failed = status { announce(irStatusText(status, ready: true)) }
            }
            if sayFailure, case .failed(_, let reason) = status { message = "Amplifier: \(reason)" }
        }
    }

    // MARK: actions (Actions.swift)

    /// An id for a new action block.
    func newActionId() -> String { HomeHubCore.newActionId(pages) { UInt64.random(in: 0...UInt64.max) } }

    /// Runs `action`'s steps in order (`runSteps`); the header says which failed. Runs on when the page is left; one
    /// action at a time.
    func runAction(_ action: Action, tv: ActionTargets, hisense: TvTargets) {
        if actionRunning {
            message = "An action is still running"
            return
        }
        actionRunning = true
        let page = pageId
        let names: (String) -> String? = { [weak self] key in self?.outputs.first { $0.key == key }?.name }
        Task {
            defer { actionRunning = false }
            let result = await runSteps(action, outputName: names, run: { [weak self] step in
                guard let self else { return "app closed" }
                return await self.runStep(step, tv, hisense)
            }, pause: { ms in
                try? await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000)
            }, progress: { [weak self] text in
                self?.actionRun = ActionRun(pageId: page, actionId: action.id, text: text, done: false)
            })
            actionRun = ActionRun(pageId: page, actionId: action.id, text: result.text, done: true, failed: result.failed)
            announce(result.text)
        }
    }

    /// VoiceOver reads [text] out (the header's status line changes without focus; Android marks it a live region).
    private func announce(_ text: String) {
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    /// One step of an action; nil when it worked, else why not.
    private func runStep(_ step: Step, _ tv: ActionTargets, _ hisense: TvTargets) async -> String? {
        do {
            switch step.kind {
            case .ir:
                if irBridge.isEmpty { return "IR Bridge not set up" }
                if demo { DemoLog.shared.keys.append(step.key); return nil }
                try await bridge.press(irBridge, bridgeLogin, irKeyOf(step))
                return nil
            case .wait:
                return nil // runSteps waits
            case .switchOn, .switchOff:
                guard let o = outputs.first(where: { $0.key == step.output }) else { return "switch removed" }
                if demo { return nil }
                try await shelly.set(o.device.address, o.channel, step.kind == .switchOn)
                // Show what the device reports now, not what was asked for (AGENTS.md).
                statuses[o.device.id] = try await shelly.switches(o.device.address)
                return nil
            case .stickOn, .stickOff:
                return await tv.stickPower(step.kind == .stickOn)
            case .tvWake:
                // On over the TV's own protocol when it answers; a TV in deep standby (or not paired) gets Wake-on-LAN.
                if await hisense.tvPower(true) == nil || tv.wakeTv() { return nil }
                return "TV not reachable, and no MAC address for Wake-on-LAN (Settings > TV)"
            case .tvOff:
                return await hisense.tvPower(false)
            case .tvInput:
                return await hisense.tvInput(step.key)
            case .tvKey:
                return await hisense.tvKey(step.key)
            }
        } catch let e as BridgeError {
            return e.message
        } catch {
            return "no answer"
        }
    }
}

/// The amplifier's volume keys for the TV pages (Settings > TV, "Volume keys control"): the IR Bridge's keys.
extension HomeModel: AmpVolume {
    var ampReady: Bool { !irBridge.isEmpty }
    func ampVolume(up: Bool, repeated: Bool) { press(up ? AmpKeys.volumeUp : AmpKeys.volumeDown, repeated: repeated, sayFailure: true) }
    func ampMute() { press(AmpKeys.mute, sayFailure: true) }
}
