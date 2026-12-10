import XCTest
@testable import HomeHub
import HomeHubCore

/// Storage on the phone: what goes in comes back, every key is a classified `SettingKey`, credentials stay in the
/// Keychain. Made-up devices and login.
final class StoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "homehub-store-tests"

    override func setUp() {
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() { UserDefaults().removePersistentDomain(forName: suite) }

    func testHouseholdAndPreferencesRoundTrip() {
        let store = Store(defaults: defaults)
        let d = SavedDevice(id: "shellyplus1pm-112233445566", address: "192.0.2.11", app: "Plus1PM", gen: 2, channels: 1,
                            outputs: [0: OutputPrefs(name: "Ceiling", room: "Aisle", icon: "ceiling")])
        let tv = VolumeTv(name: "Lounge TV", host: "192.0.2.30", port: 38400, control: "/ctl/rc", mac: "02:00:5e:00:00:30")
        let h = Household(devices: [d], outputOrder: [outputKey(d.id, 0)], roomOrder: ["Aisle"], irBridge: "192.0.2.20", tv: tv)
        store.household = h
        XCTAssertEqual(store.household, h)
        let page = CustomPage(id: "k3", title: "Movie night", sections: [PageSection([Block(.hdmi)])])
        let p = Preferences(switchView: .all, menuOrder: ["TV"], menuNames: ["AMP": "Amp"], appearance: Appearance(style: .glass, palette: "nord", scanlines: false),
                            pages: [page], switchLayout: .grid, remote: RemoteBehaviour(haptics: false), apps: [AppLink(name: "YouTube", link: "https://www.youtube.com")])
        store.preferences = p
        XCTAssertEqual(store.preferences, p)
    }

    func testEveryStoredKeyIsClassified() {
        let store = Store(defaults: defaults)
        store.household = Household(devices: [], outputOrder: ["a/0"], roomOrder: ["x"], irBridge: "192.0.2.20",
                                    tv: VolumeTv(name: "T", host: "192.0.2.30", port: 1, control: "/c"))
        store.preferences = Preferences(switchView: .rooms, remote: RemoteBehaviour(), apps: [])
        store.lastSection = .amp
        store.lastPage = "k3"
        store.backHintShown = true
        store.appIcon = "nord"
        store.pairedTvs = [PairedTv(name: "Stick", host: "192.0.2.10", pin: "made-up")]
        store.activeTv = 0
        let written = Set(defaults.dictionaryRepresentation().keys).intersection(Set(defaults.persistentDomain(forName: suite)?.keys ?? [:].keys))
        let known = Set(SettingKey.allCases.map(\.rawValue))
        XCTAssertTrue(written.isSubset(of: known), "unclassified keys: \(written.subtracting(known))")
    }

    func testBridgeLoginIsInTheKeychainNotTheSettings() {
        let secrets = SecretStore()
        secrets.bridgeLogin = BridgeLogin(user: "bridge-user", password: "made-up")
        XCTAssertEqual(secrets.bridgeLogin, BridgeLogin(user: "bridge-user", password: "made-up"))
        XCTAssertFalse(UserDefaults.standard.dictionaryRepresentation().values.contains { "\($0)".contains("made-up") })
        secrets.bridgeLogin = nil
        XCTAssertNil(secrets.bridgeLogin)
    }
}
