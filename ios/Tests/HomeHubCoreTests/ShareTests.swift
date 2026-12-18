import Foundation
import XCTest
@testable import HomeHubCore

/// Sharing the setup (docs/SHARING.md), as Android's ShareTest. Made-up devices and addresses throughout.
final class ShareTests: XCTestCase {
    let lamp = SavedDevice(id: "shellyplus2pm-a0b1c2d3e4f5", address: "192.0.2.10", app: "Plus2PM", gen: 2, channels: 2)
        .withPrefs(0, OutputPrefs(name: "Lamp", room: "Living room", icon: "lamp"))
        .withPrefs(1, OutputPrefs(name: "Strip", room: "Living room", icon: "strip"))
    let ceiling = SavedDevice(id: "shellyplus1pm-112233445566", address: "192.0.2.11", app: "Plus1PM", gen: 2, channels: 1)
        .withPrefs(0, OutputPrefs(name: "Ceiling", room: "Aisle", icon: "ceiling"))
    let tv = VolumeTv(name: "Lounge TV", host: "192.0.2.30", port: 38400, control: "/ctl/rc", mac: "02:00:5e:00:00:30")
    let apps = [AppLink(name: "YouTube", link: "https://www.youtube.com"), AppLink(name: "Netflix", link: "dial://Netflix"), AppLink(name: "Home", link: "key://3")]

    func testFixtureLinks() throws {
        for c in cases("setup-share.json") {
            let name = c.optString("name")
            let e = c.optObject("expected")!
            if e.has("household") {
                let got = try SetupShare.fromLink(c.optString("input"))
                if e.isNull("household") {
                    XCTAssertNil(got.household, name)
                } else {
                    let want = try SetupShare.fromJson(Json.text(e.optObject("household")!.raw)).household
                    XCTAssertEqual(got.household, want, name)
                    XCTAssertEqual(got.household!.devices.sorted { $0.id < $1.id }, [ceiling, lamp].sorted { $0.id < $1.id }, name)
                }
                let prefs = e.optObject("preferences").map { p -> Preferences in
                    var names = [String: String]()
                    if let n = p.optObject("menuNames") { for k in n.keys { names[k] = n.optString(k) } }
                    let d = Appearance()
                    return Preferences(
                        switchView: SwitchView(rawValue: p.optString("switchView"))!,
                        menuOrder: Json.strings(p.optArray("menuOrder")),
                        menuNames: names,
                        appearance: Appearance(style: p.optString("style").isEmpty ? d.style : UiStyle(rawValue: p.optString("style"))!,
                                               palette: p.optString("palette").isEmpty ? d.palette : p.optString("palette"),
                                               scanlines: p.optBool("scanlines", d.scanlines),
                                               corners: Corners.byId(p.optString("corners")),
                                               backdrop: Backdrop.byId(p.optString("backdrop")),
                                               keySize: KeySize.byId(p.optString("keySize")),
                                               textSize: TextSize.byId(p.optString("textSize"))),
                        pages: p.has("pages") ? PagesJson.fromJson(p.optArray("pages")) : nil, // as on Android
                        switchLayout: p.optString("switchLayout").isEmpty ? .list : SwitchLayout(rawValue: p.optString("switchLayout"))!,
                        remote: p.optObject("remote").map { r in
                            RemoteBehaviour(haptics: r.optBool("haptics"), smoothPress: r.optBool("smoothPress"), keepAwake: r.optBool("keepAwake"),
                                            theater: r.optBool("theater"), tvVolume: r.optBool("tvVolume"), ampVolume: r.optBool("ampVolume"))
                        },
                        apps: p.optArray("apps").map { $0.map { JsonObject($0 as! [String: Any]) }.map { AppLink(name: $0.optString("name"), link: $0.optString("link")) } }
                    )
                }
                XCTAssertEqual(got.preferences, prefs, name)
                let secrets = e.optObject("secrets").map { s in
                    Secrets(irBridge: s.optObject("irBridge").map { BridgeLogin(user: $0.optString("user"), password: $0.optString("password")) })
                }
                XCTAssertEqual(got.secrets, secrets, name)
            } else {
                XCTAssertThrowsError(try SetupShare.fromLink(c.optString("input")), name) { err in
                    XCTAssertEqual((err as? ShareError)?.message, e.optString("error"), name)
                }
            }
        }
    }

    func testRoundTrip() throws {
        let h = Household(devices: [lamp, ceiling], outputOrder: [outputKey(ceiling.id, 0), outputKey(lamp.id, 1)], roomOrder: ["Aisle"])
        let page = CustomPage(id: "k3", title: "Movie night", sections: [
            PageSection([Block(.hdmi), Block(.action, action: Action(id: "a1", name: "All on", steps: [Step(.stickOn), Step(.wait, seconds: 3), Step(.ir, key: "Amp Power")]))]),
            PageSection([Block(.switchOutput, output: "shellyplus1pm-112233445566/0")]),
        ])
        let setup = SharedSetup(household: h, preferences: Preferences(
            switchView: .all, menuOrder: ["TV", "SWITCHES"], menuNames: ["SWITCHES": "Lights"], appearance: Appearance(style: .glass, palette: "nord", scanlines: false, corners: .square, backdrop: .black, keySize: .large, textSize: .small),
            pages: [page], switchLayout: .grid))
        let link = SetupShare.toLink(setup)
        XCTAssertTrue(link.hasPrefix(SetupShare.linkPrefix))
        XCTAssertEqual(try SetupShare.fromLink(link), setup)
        for s in [
            SharedSetup(household: h, preferences: nil),
            SharedSetup(household: nil, preferences: Preferences(switchView: .all)),
            // A household with no devices is still a household (an empty list), not "left out".
            SharedSetup(household: Household(devices: [], outputOrder: [], roomOrder: []), preferences: nil),
            SharedSetup(household: Household(devices: h.devices, outputOrder: h.outputOrder, roomOrder: h.roomOrder, irBridge: "192.0.2.20"), preferences: nil,
                        secrets: Secrets(irBridge: BridgeLogin(user: "bridge-user", password: "made-up"))),
            SharedSetup(household: Household(devices: h.devices, outputOrder: h.outputOrder, roomOrder: h.roomOrder, tv: tv),
                        preferences: Preferences(switchView: .rooms, remote: RemoteBehaviour(haptics: false, theater: true), apps: apps)),
        ] {
            XCTAssertEqual(try SetupShare.fromLink(SetupShare.toLink(s)), s)
        }
    }

    /// Both encoders (Apple's zlib on the phone, stored blocks elsewhere) give data every inflater reads; stored blocks
    /// count towards the size limit too.
    func testDeflateRoundTripsAndInflateKeepsItsLimit() throws {
        let text = Array(String(repeating: "{\"name\":\"Some longer output name\",\"room\":\"A room\"},", count: 40).utf8)
        XCTAssertEqual(try Deflate.inflate(Deflate.stored(text)), text)
        XCTAssertEqual(try Deflate.inflate(Deflate.deflate(text)), text)
        XCTAssertEqual(try Deflate.inflate(Deflate.stored([])), [])
        XCTAssertThrowsError(try Deflate.inflate(Deflate.stored([UInt8](repeating: 65, count: 70_000)), limit: 64 * 1024)) {
            XCTAssertTrue($0 is Deflate.TooLarge)
        }
    }

    /// Hostile input from a link or a device must never crash: numbers out of range, fullwidth digits, odd padding.
    func testHostileInputIsRefusedNotFatal() {
        XCTAssertEqual(Json.int(1e300), Int(Int32.max))
        XCTAssertNil(Json.int("nan"))
        XCTAssertNil(Json.int("0x10"))
        XCTAssertEqual(Json.int(" 5\n"), 5)
        XCTAssertNil(Json.double(Double.infinity))
        XCTAssertEqual(formatDelay(.nan), "0 s")
        XCTAssertEqual(formatWatts(-1e20), "-100000000000000.0 W")
        XCTAssertNil(parsePairingCode("１２３４５６"))
        XCTAssertNotNil(parsePairingCode("1A2B3C\n"))
        XCTAssertNil(Wol.parseMac("０２:１Ａ:00:00:00:01"))
        XCTAssertNil(Base64Url.decode("QQ="))
        XCTAssertNil(Base64Url.decode("Q=Q"))
        XCTAssertEqual(Base64Url.decode("QQ=="), [0x41])
        XCTAssertEqual(DeviceJson.decode(#"[{"id":"a","address":"192.0.2.1","channels":-1}]"#).first?.channels, 0)
    }

    /// The app connects to the checked bytes, written out plainly: "010.0.0.1" is 10.0.0.1 here (as in Java), never the
    /// octal 8.0.0.1 a C resolver would read; signs and non-ASCII digits are not addresses.
    func testIpLiteralsAreReadOneWayOnly() {
        XCTAssertEqual(parseIpLiteral("010.0.0.1").map(ipLiteral), "10.0.0.1")
        XCTAssertNil(parseIpLiteral("fe80::+1"))
        XCTAssertNil(parseIpLiteral("１0.0.0.1"))
        XCTAssertEqual(parseIpLiteral("fe80::1").map(ipLiteral), "fe80:0:0:0:0:0:0:1")
    }

    func testSixOutputsFitEasilyIntoOneQrCode() {
        let devices = (1...5).map { n in
            SavedDevice(id: "shellyplus1pm-00000000000\(n)", address: "192.0.2.\(n)", app: "Plus1PM", gen: 2, channels: 1)
                .withPrefs(0, OutputPrefs(name: "Some longer output name \(n)", room: "A room with a long name", icon: "ceiling"))
        }
        let link = SetupShare.toLink(SharedSetup(
            household: Household(devices: devices, outputOrder: devices.map { outputKey($0.id, 0) }, roomOrder: ["A room with a long name"], irBridge: "192.0.2.20", tv: tv),
            preferences: Preferences(switchView: .rooms, remote: RemoteBehaviour(), apps: apps + apps)))
        // A QR code at error correction M holds 2331 bytes; stay far below so the code stays easy to scan. Only measurable
        // where the app's real compression runs (on Linux the core writes uncompressed blocks).
        #if canImport(Compression)
        XCTAssertLessThan(link.count, 1000, "link is \(link.count) chars")
        #else
        _ = link
        #endif
    }

    /// The tripwire (Android: ShareTest): every key is classified (the switch in `SettingKey.kind` makes that a
    /// compile error), and the classes are the ones both apps read from spec/fixtures/setting-keys.json.
    func testEverySettingIsClassifiedLikeOnAndroid() {
        let fixture = fixture("setting-keys.json")
        func keys(_ name: String) -> Set<String> { Set(Json.strings(fixture.optArray(name))) }
        XCTAssertEqual(Set(SettingKey.of(.household).map(\.rawValue)), keys("household"))
        XCTAssertEqual(Set(SettingKey.of(.preference).map(\.rawValue)), keys("preference"))
        XCTAssertEqual(Set(SettingKey.of(.state).map(\.rawValue)), keys("state").union(keys("iosOnlyState")))
    }

    func testImportReplacesSharedDevicesAndKeepsLocalOnes() {
        let localOnly = SavedDevice(id: "shellyplugmg3-0a1b2c3d4e5f", address: "192.0.2.14", app: "PlugMG3", gen: 3, channels: 1)
            .withPrefs(0, OutputPrefs(name: "Socket", room: "Kitchen", icon: "socket"))
        let localLamp = lamp.withPrefs(0, OutputPrefs(name: "Old name"))
        let local = Household(devices: [localLamp, localOnly], outputOrder: [outputKey(localOnly.id, 0)], roomOrder: ["Kitchen"], irBridge: "192.0.2.21", tv: tv)
        let shared = Household(devices: [lamp, ceiling], outputOrder: [outputKey(ceiling.id, 0)], roomOrder: ["aisle", "kitchen"])
        let merged = SetupShare.merge(local, shared)
        // Sorted by model name, then id (as on Android).
        XCTAssertEqual(merged.devices.map(\.id), [localOnly.id, ceiling.id, lamp.id])
        XCTAssertEqual(merged.devices.first { $0.id == lamp.id }, lamp)
        XCTAssertEqual(merged.outputOrder, [outputKey(ceiling.id, 0), outputKey(localOnly.id, 0)])
        XCTAssertEqual(merged.roomOrder, ["aisle", "kitchen"])
        XCTAssertEqual(merged.irBridge, "192.0.2.21")
        XCTAssertEqual(merged.tv, tv)
    }
}
