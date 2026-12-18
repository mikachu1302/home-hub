import Foundation
import Security
import HomeHubCore

/// Device list and settings, every key a `SettingKey` (classified household / preference / state, docs/SHARING.md),
/// in the same formats as the Android app. They live in one JSON file in Application Support that is excluded from
/// backups, as Android's backup is off: not in UserDefaults, which iCloud and device backups copy. No secrets here:
/// credentials go to `SecretStore`. Demo mode and tests use a store in memory.
final class Store {
    private var values: [String: Any]
    private let file: URL?

    /// The app's one store (both view models share it, so neither overwrites the other's keys).
    static let app: Store = Demo.enabled ? Demo.store() : Store(file: defaultFile)

    private static var defaultFile: URL? {
        try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("settings.json")
    }

    /// [file] nil: in memory only.
    init(file: URL?) {
        self.file = file
        let data = file.flatMap { try? Data(contentsOf: $0) }
        values = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }

    private func save() {
        guard var file, let data = try? JSONSerialization.data(withJSONObject: values) else { return }
        try? data.write(to: file, options: .atomic)
        var noBackup = URLResourceValues()
        noBackup.isExcludedFromBackup = true
        try? file.setResourceValues(noBackup)
    }

    private func put(_ key: SettingKey, _ value: Any?) {
        values[key.rawValue] = value
        save()
    }

    func string(_ key: SettingKey) -> String? { values[key.rawValue] as? String }
    func set(_ key: SettingKey, _ value: String?) { put(key, value) }
    func bool(_ key: SettingKey, _ fallback: Bool) -> Bool { values[key.rawValue] as? Bool ?? fallback }
    func set(_ key: SettingKey, _ value: Bool) { put(key, value) }
    func int(_ key: SettingKey) -> Int { values[key.rawValue] as? Int ?? 0 }
    func set(_ key: SettingKey, _ value: Int) { put(key, value) }

    /// Every key stored so far (for the classification test).
    var keys: [String] { Array(values.keys) }

    private func list(_ key: SettingKey) -> [String] { Json.strings(Json.parse(string(key) ?? "[]") as? [Any]) }
    private func setList(_ key: SettingKey, _ value: [String]) { set(key, Json.text(value)) }

    // MARK: household (shared)

    var devices: [SavedDevice] {
        get { DeviceJson.decode(string(.devices)) }
        set { set(.devices, DeviceJson.encode(newValue)) }
    }
    var outputOrder: [String] { get { list(.outputOrder) } set { setList(.outputOrder, newValue) } }
    var roomOrder: [String] { get { list(.roomOrder) } set { setList(.roomOrder, newValue) } }
    /// The IR Bridge's address (IP or host name); blank = not set up. Its login is in `SecretStore`.
    var irBridge: String { get { string(.irBridge) ?? "" } set { set(.irBridge, newValue) } }

    /// The TV for volume and Wake-on-LAN (Settings > TV), stored as Android stores it.
    var volumeTv: VolumeTv? {
        get {
            guard let o = string(.tvAudio).flatMap({ JsonObject(text: $0) }), o.has("host") else { return nil }
            let mac = o.optString("mac")
            return VolumeTv(name: o.optString("name"), host: o.optString("host"), port: o.optInt("port"), control: o.optString("control"),
                            mac: mac.isEmpty ? nil : mac)
        }
        set {
            guard let tv = newValue else { set(.tvAudio, nil); return }
            var o: [String: Any] = ["name": tv.name, "host": tv.host, "port": tv.port, "control": tv.control]
            if let mac = tv.mac { o["mac"] = mac }
            set(.tvAudio, Json.text(o))
        }
    }

    var household: Household {
        get { Household(devices: devices, outputOrder: outputOrder, roomOrder: roomOrder, irBridge: irBridge, tv: volumeTv) }
        set {
            devices = newValue.devices
            outputOrder = newValue.outputOrder
            roomOrder = newValue.roomOrder
            irBridge = newValue.irBridge
            if let tv = newValue.tv { volumeTv = tv } // none shared: keep this phone's
        }
    }

    // MARK: preferences (shared, taken over on request)

    var switchView: SwitchView { get { SwitchView(rawValue: string(.switchView) ?? "") ?? .rooms } set { set(.switchView, newValue.rawValue) } }
    var switchLayout: SwitchLayout { get { SwitchLayout(rawValue: string(.switchLayout) ?? "") ?? .list } set { set(.switchLayout, newValue.rawValue) } }
    var menuOrder: [String] { get { list(.menuOrder) } set { setList(.menuOrder, newValue) } }
    var menuNames: [String: String] {
        get {
            guard let o = JsonObject(text: string(.menuNames) ?? "{}") else { return [:] }
            var out = [String: String]()
            for k in o.keys { out[k] = o.optString(k) }
            return out
        }
        set { set(.menuNames, Json.text(newValue)) }
    }
    var appearance: Appearance {
        get {
            let d = Appearance()
            return Appearance(style: UiStyle(rawValue: string(.style) ?? "") ?? d.style, palette: string(.palette) ?? d.palette,
                              scanlines: bool(.scanlines, d.scanlines), corners: Corners.byId(string(.corners)),
                              backdrop: Backdrop.byId(string(.backdrop)), keySize: KeySize.byId(string(.keySize)),
                              textSize: TextSize.byId(string(.textSize)))
        }
        set {
            set(.style, newValue.style.rawValue)
            set(.palette, newValue.palette)
            set(.scanlines, newValue.scanlines)
            set(.corners, newValue.corners.rawValue)
            set(.backdrop, newValue.backdrop.rawValue)
            set(.keySize, newValue.keySize.rawValue)
            set(.textSize, newValue.textSize.rawValue)
        }
    }
    var pages: [CustomPage] { get { PagesJson.decode(string(.pages)) } set { set(.pages, PagesJson.encode(newValue)) } }

    var remote: RemoteBehaviour {
        get {
            let d = RemoteBehaviour()
            return RemoteBehaviour(haptics: bool(.tvHaptics, d.haptics), smoothPress: bool(.tvSmoothPress, d.smoothPress),
                                   keepAwake: bool(.tvKeepAwake, d.keepAwake), theater: bool(.tvTheater, d.theater), tvVolume: bool(.tvVolume, d.tvVolume),
                                   ampVolume: bool(.tvAmpVolume, d.ampVolume))
        }
        set {
            set(.tvHaptics, newValue.haptics); set(.tvSmoothPress, newValue.smoothPress); set(.tvKeepAwake, newValue.keepAwake)
            set(.tvTheater, newValue.theater); set(.tvVolume, newValue.tvVolume); set(.tvAmpVolume, newValue.ampVolume)
        }
    }

    /// The Android TV page's app shortcuts (tv-remote's defaults until the user changes them).
    var apps: [AppLink] { get { parseApps(string(.tvApps)) } set { set(.tvApps, appsToJson(newValue)) } }

    var preferences: Preferences {
        get { Preferences(switchView: switchView, menuOrder: menuOrder, menuNames: menuNames, appearance: appearance, pages: pages,
                          switchLayout: switchLayout, remote: remote, apps: apps) }
        set {
            switchView = newValue.switchView
            menuOrder = newValue.menuOrder
            menuNames = newValue.menuNames
            appearance = newValue.appearance
            if let p = newValue.pages { pages = p } // nil: keep this phone's pages
            switchLayout = newValue.switchLayout
            if let r = newValue.remote { remote = r }
            if let a = newValue.apps { apps = a }
        }
    }

    // MARK: state (this phone only)

    var lastPage: String { get { string(.lastPage) ?? "" } set { set(.lastPage, newValue) } }
    var lastSection: AppSection {
        get { AppSection(rawValue: string(.lastSection) ?? "") ?? .menu }
        set { set(.lastSection, (newValue == .settings ? AppSection.menu : newValue).rawValue) }
    }
    var backHintShown: Bool { get { bool(.backHint, false) } set { set(.backHint, newValue) } }
    var appIcon: String { get { string(.appIcon) ?? "" } set { set(.appIcon, newValue) } }

    var pairedTvs: [PairedTv] { get { parseTvs(string(.tvPaired)) } set { set(.tvPaired, tvsToJson(newValue)) } }
    var activeTv: Int { get { int(.tvActive) } set { set(.tvActive, newValue) } }
}

/// Credentials (AGENTS.md: never in plain settings): the Keychain, this device only, never in a backup. In demo mode
/// a made-up login in memory, so screenshots never touch the Keychain.
final class SecretStore {
    private let service = "io.github.mikachu1302.homehub.secrets"
    private let bridgeAccount = "ir_bridge_login"
    private let vidaaIdentityAccount = "vidaa_identity"
    private let vidaaPairingAccount = "vidaa_pairing"
    private let memory: Bool
    private var memoryLogin: BridgeLogin?
    private var memoryValues = [String: String]()

    static let app = Demo.enabled ? SecretStore(memory: BridgeLogin(user: "demo", password: "demo")) : SecretStore()

    init() { memory = false }

    init(memory login: BridgeLogin?) {
        memory = true
        memoryLogin = login
    }

    var bridgeLogin: BridgeLogin? {
        get {
            if memory { return memoryLogin }
            guard let text = read(bridgeAccount), let o = JsonObject(text: text) else { return nil }
            let login = BridgeLogin(user: o.optString("user"), password: o.optString("password"))
            return login.user.isEmpty ? nil : login
        }
        set {
            if memory { memoryLogin = newValue; return }
            write(bridgeAccount, newValue.map { Json.text(["user": $0.user, "password": $0.password]) })
        }
    }

    /// The client certificate and key the Hisense TV asks for, imported by the user (Settings > TV); never shared.
    var vidaaIdentity: VidaaIdentity? {
        get { VidaaIdentity.fromJson(text(vidaaIdentityAccount)) }
        set { setText(vidaaIdentityAccount, newValue?.toJson()) }
    }

    /// This phone's pairing with the Hisense TV (login, tokens, the TV's certificate); never shared.
    var vidaaPairing: VidaaPairing? {
        get { VidaaPairing.fromJson(text(vidaaPairingAccount)) }
        set { setText(vidaaPairingAccount, newValue?.toJson()) }
    }

    private func text(_ account: String) -> String? { memory ? memoryValues[account] : read(account) }

    private func setText(_ account: String, _ value: String?) {
        if memory { memoryValues[account] = value } else { write(account, value) }
    }

    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    private func read(_ account: String) -> String? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func write(_ account: String, _ value: String?) {
        SecItemDelete(query(account) as CFDictionary)
        guard let value else { return }
        var q = query(account)
        q[kSecValueData as String] = Data(value.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
}
