import XCTest
@testable import HomeHub
import HomeHubCore

/// Storage on the phone: what goes in comes back, it stays out of backups, every key is a classified `SettingKey`,
/// credentials stay in the Keychain. Made-up devices and login.
final class StoreTests: XCTestCase {
    private var file: URL!

    override func setUp() {
        file = FileManager.default.temporaryDirectory.appendingPathComponent("store-test-\(UUID().uuidString).json")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: file) }

    func testHouseholdAndPreferencesRoundTripThroughTheFile() throws {
        let store = Store(file: file)
        let d = SavedDevice(id: "shellyplus1pm-112233445566", address: "192.0.2.11", app: "Plus1PM", gen: 2, channels: 1,
                            outputs: [0: OutputPrefs(name: "Ceiling", room: "Aisle", icon: "ceiling")])
        let tv = VolumeTv(name: "Lounge TV", host: "192.0.2.30", port: 38400, control: "/ctl/rc", mac: "02:00:5e:00:00:30")
        let h = Household(devices: [d], outputOrder: [outputKey(d.id, 0)], roomOrder: ["Aisle"], irBridge: "192.0.2.20", tv: tv)
        let page = CustomPage(id: "k3", title: "Movie night", sections: [PageSection([Block(.hdmi)])])
        let p = Preferences(switchView: .all, menuOrder: ["TV"], menuNames: ["AMP": "Amp"], appearance: Appearance(style: .glass, palette: "nord", scanlines: false, corners: .square, backdrop: .black, keySize: .large, textSize: .small),
                            pages: [page], switchLayout: .grid, remote: RemoteBehaviour(haptics: false), apps: [AppLink(name: "YouTube", link: "https://www.youtube.com")])
        store.household = h
        store.preferences = p
        store.activeTv = 1
        // A new store on the same file reads it all back (the app's next start).
        let again = Store(file: file)
        XCTAssertEqual(again.household, h)
        XCTAssertEqual(again.preferences, p)
        XCTAssertEqual(again.activeTv, 1)
        // Out of iCloud and device backups, as Android's backup is off.
        XCTAssertEqual(try file.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }

    func testEveryStoredKeyIsClassified() {
        let store = Store(file: nil)
        store.household = Household(devices: [], outputOrder: ["a/0"], roomOrder: ["x"], irBridge: "192.0.2.20",
                                    tv: VolumeTv(name: "T", host: "192.0.2.30", port: 1, control: "/c"))
        store.preferences = Preferences(switchView: .rooms, remote: RemoteBehaviour(), apps: [])
        store.lastSection = .amp
        store.lastPage = "k3"
        store.backHintShown = true
        store.appIcon = "nord"
        store.pairedTvs = [PairedTv(name: "Stick", host: "192.0.2.10", pin: "made-up")]
        store.activeTv = 0
        let known = Set(SettingKey.allCases.map(\.rawValue))
        XCTAssertTrue(Set(store.keys).isSubset(of: known), "unclassified keys: \(Set(store.keys).subtracting(known))")
    }

    func testBridgeLoginIsInTheKeychainNotTheSettings() {
        let secrets = SecretStore()
        secrets.bridgeLogin = BridgeLogin(user: "bridge-user", password: "made-up")
        XCTAssertEqual(secrets.bridgeLogin, BridgeLogin(user: "bridge-user", password: "made-up"))
        secrets.bridgeLogin = nil
        XCTAssertNil(secrets.bridgeLogin)
    }
}
