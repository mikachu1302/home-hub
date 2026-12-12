import Foundation
import XCTest
@testable import HomeHubCore

/// The repository's spec/fixtures folder (the same files the Android tests read).
let fixturesDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("spec/fixtures")

func fixture(_ file: String) -> JsonObject {
    let text = try! String(contentsOf: fixturesDir.appendingPathComponent(file), encoding: .utf8)
    return JsonObject(text: text)!
}

func cases(_ file: String) -> [JsonObject] {
    let all = (fixture(file).optArray("cases") ?? []).compactMap { $0 as? [String: Any] }.map(JsonObject.init)
    XCTAssertFalse(all.isEmpty, "\(file) has no cases")
    return all
}

/// A string input is the raw response text; anything else is a JSON document.
func raw(_ c: JsonObject) -> String {
    if let s = c.raw["input"] as? String { return s }
    return Json.text(c.raw["input"]!)
}

/// Runs every case in spec/fixtures (made-up data) against the core, as Android's FixtureTest does.
final class FixtureTests: XCTestCase {
    func testIdentity() {
        for c in cases("shelly-identity.json") {
            let name = c.optString("name")
            let got = ShellyJson.parseIdentity(raw(c))
            if c.isNull("expected") {
                XCTAssertNil(got, name)
            } else {
                let e = c.optObject("expected")!
                XCTAssertEqual(got, ShellyInfo(id: e.optString("id"), model: e.optString("model"), gen: e.optInt("gen"), app: e.optString("app"),
                                               auth: e.optBool("auth")), name)
            }
        }
    }

    func testRpcEnvelope() throws {
        for c in cases("shelly-rpc.json") {
            let name = c.optString("name")
            let e = c.optObject("expected")!
            if let want = e.optObject("result") {
                XCTAssertEqual(Json.text(try ShellyJson.result(raw(c)).raw), Json.text(want.raw), name)
            } else {
                XCTAssertThrowsError(try ShellyJson.result(raw(c)), name) { err in
                    XCTAssertEqual((err as? ShellyError)?.message, e.optString("error"), name)
                }
            }
        }
    }

    func testSwitchStatus() {
        for c in cases("shelly-switch-status.json") {
            let want = (c.optArray("expected") ?? []).map { JsonObject($0 as! [String: Any]) }.map { o in
                SwitchStatus(channel: o.optInt("channel"), on: o.optBool("on"), watts: o.isNull("watts") ? nil : o.optDouble("watts"),
                             voltage: o.isNull("voltage") ? nil : o.optDouble("voltage"))
            }
            XCTAssertEqual(ShellyJson.parseSwitches(JsonObject(text: raw(c))!), want, c.optString("name"))
        }
    }

    func testSwitchConfig() {
        for c in cases("shelly-switch-config.json") {
            let e = c.optObject("expected")!
            let want = SwitchConfig(channel: e.optInt("channel"), autoOff: e.optBool("autoOff"), autoOffDelay: e.optDouble("autoOffDelay", 0),
                                    autoOn: e.optBool("autoOn"), autoOnDelay: e.optDouble("autoOnDelay", 0))
            XCTAssertEqual(ShellyJson.parseSwitchConfig(JsonObject(text: raw(c))!), want, c.optString("name"))
        }
    }

    func testDelayFormat() {
        for c in cases("delay-format.json") {
            XCTAssertEqual(formatDelay(c.optDouble("input", -1)), c.optString("expected"), c.optString("name"))
        }
    }

    func testWattsFormat() {
        for c in cases("watts-format.json") {
            XCTAssertEqual(formatWatts(c.optDouble("input", .nan)), c.optString("expected"), c.optString("name"))
        }
    }

    func testLanAddress() {
        for c in cases("lan-address.json") {
            let name = c.optString("name")
            guard let bytes = parseIpLiteral(c.optString("input")) else { XCTFail("\(name): not a literal"); continue }
            XCTAssertEqual(isLanAddress(bytes), c.optBool("expected"), name)
        }
    }

    func testRoomGrouping() {
        for c in cases("room-grouping.json") {
            let input = c.optObject("input")!
            let items = (input.optArray("outputs") ?? []).map { JsonObject($0 as! [String: Any]) }.map { ($0.optString("name"), $0.optString("room")) }
            let order = Json.strings(input.optArray("roomOrder"))
            let want = (c.optArray("expected") ?? []).map { JsonObject($0 as! [String: Any]) }.map { g in
                "\(g.isNull("room") ? "nil" : g.optString("room")): \(Json.strings(g.optArray("items")))"
            }
            let got = groupByRoom(items, { $0.1 }, order).map { "\($0.room ?? "nil"): \($0.items.map(\.0))" }
            XCTAssertEqual(got, want, c.optString("name"))
        }
    }

    /// The expected pages, built without the parser under test.
    static func pagesOf(_ a: [Any]?) -> [CustomPage] {
        (a ?? []).map { JsonObject($0 as! [String: Any]) }.map { p in
            CustomPage(id: p.optString("id"), title: p.optString("title"), sections: (p.optArray("sections") ?? []).map { s in
                PageSection((JsonObject(s as! [String: Any]).optArray("blocks") ?? []).map { b in
                    let o = JsonObject(b as! [String: Any])
                    let kind = BlockKind.allCases.first { $0.id == o.optString("kind") }!
                    return kind == .action ? Block(kind, action: actionOf(o)) : Block(kind, output: o.optString("output"))
                })
            })
        }
    }

    static func actionOf(_ b: JsonObject) -> Action {
        Action(id: b.optString("id"), name: b.optString("name"), steps: (b.optArray("steps") ?? []).map { JsonObject($0 as! [String: Any]) }.map { s in
            Step(StepKind.allCases.first { $0.id == s.optString("do") }!, key: s.optString("key"), output: s.optString("output"), seconds: s.optInt("seconds"), name: s.optString("name"))
        })
    }

    func testCustomPages() {
        for c in cases("custom-pages.json") {
            XCTAssertEqual(PagesJson.decode(raw(c)), Self.pagesOf(c.optArray("expected")), c.optString("name"))
        }
    }

    func testMenuOrder() {
        for c in cases("menu-order.json") {
            let input = c.optObject("input")!
            let pages = Json.strings(input.optArray("pages")).map { CustomPage(id: $0, title: "Page") }
            XCTAssertEqual(menuIds(Json.strings(input.optArray("order")), pages), Json.strings(c.optArray("expected")), c.optString("name"))
        }
    }

    func testActionRun() async {
        for c in cases("action-run.json") {
            let name = c.optString("name")
            let input = c.optObject("input")!
            // The action through the stored format, as custom-pages.json reads it.
            var stored = input.optObject("action")!.raw
            stored["kind"] = "action"
            stored["id"] = "a"
            let action = PagesJson.fromJson([["id": "p", "sections": [["blocks": [stored]]]]]).first!.blocks.first!.action!
            let outputs = input.optObject("outputs")!
            let results = input.optArray("results") ?? []
            var progress = [String](), pauses = [Int64]()
            // The step that runs is the one whose progress line came last (steps may repeat, so not by value).
            let result = await runSteps(action, outputName: { outputs.has($0) ? outputs.optString($0) : nil }, run: { _ in
                Json.string(results[progress.count - 1])
            }, pause: { pauses.append($0) }, progress: { progress.append($0) })
            let e = c.optObject("expected")!
            XCTAssertEqual(progress, Json.strings(e.optArray("progress")), name)
            XCTAssertEqual(pauses, (e.optArray("pauses") ?? []).map { Int64(Json.int($0)!) }, name)
            XCTAssertEqual(result, ActionResult(text: e.optString("text"), failed: e.optBool("failed")), name)
        }
    }

    func testIrKeys() throws {
        let all = fixture("ir-keys.json")
        func keys(_ group: String) -> [IrKey] {
            (all.optArray(group) ?? []).map { JsonObject($0 as! [String: Any]) }.map { IrKey($0.optString("label"), $0.optString("bridgeName")) }
        }
        XCTAssertEqual(keys("amp"), [AmpKeys.power, AmpKeys.mute, AmpKeys.volumeUp, AmpKeys.volumeDown, AmpKeys.inputNext, AmpKeys.inputPrevious])
        XCTAssertEqual(keys("tv"), [TvIrKeys.power, TvIrKeys.mute, TvIrKeys.source, TvIrKeys.up, TvIrKeys.down, TvIrKeys.left, TvIrKeys.right,
                                    TvIrKeys.ok, TvIrKeys.back, TvIrKeys.volumeUp, TvIrKeys.volumeDown])
        XCTAssertEqual(keys("hdmi"), HdmiKeys.inputs + [HdmiKeys.next])
        let action = (all.optArray("actionKeys") ?? []).map { JsonObject($0 as! [String: Any]) }.map { "\($0.optString("bridgeName"))=\($0.optString("title"))" }
        XCTAssertEqual(actionIrKeys.map { "\($0.key.bridgeName)=\($0.title)" }, action)
        for p in (all.optArray("paths") ?? []).map({ JsonObject($0 as! [String: Any]) }) {
            let key = IrKey("x", p.optString("bridgeName"))
            XCTAssertEqual(irPressPath(key), p.optString("press"))
            XCTAssertEqual(irButtonPath(key), p.optString("state"))
        }
    }

    func testDigest() {
        let all = fixture("digest-auth.json")
        for c in (all.optArray("challenges") ?? []).map({ JsonObject($0 as! [String: Any]) }) {
            let name = c.optString("name")
            let got = Digest.parseChallenge(c.optString("input"))
            if c.isNull("expected") {
                XCTAssertNil(got, name)
            } else {
                let e = c.optObject("expected")!
                XCTAssertEqual(got, DigestChallenge(realm: e.optString("realm"), nonce: e.optString("nonce"), qop: e.isNull("qop") ? nil : e.optString("qop"),
                                                    opaque: e.isNull("opaque") ? nil : e.optString("opaque"), algorithm: e.optString("algorithm")), name)
            }
        }
        for c in (all.optArray("responses") ?? []).map({ JsonObject($0 as! [String: Any]) }) {
            func opt(_ k: String) -> String? { c.isNull(k) ? nil : c.optString(k) }
            let ch = DigestChallenge(realm: c.optString("realm"), nonce: c.optString("nonce"), qop: opt("qop"), opaque: nil, algorithm: c.optString("algorithm"))
            XCTAssertEqual(Digest.response(ch, user: c.optString("user"), password: c.optString("password"), method: c.optString("method"),
                                           uri: c.optString("uri"), nc: opt("nc"), cnonce: opt("cnonce")), c.optString("expected"), c.optString("name"))
        }
    }

    func testGeneratedDataIsCurrent() throws {
        #if os(Linux) || os(macOS)
        let root = fixturesDir.deletingLastPathComponent().deletingLastPathComponent()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["python3", root.appendingPathComponent("tools/port_data_to_swift.py").path, "--check"]
        try p.run()
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0, "GeneratedData.swift is out of date: run python3 tools/port_data_to_swift.py")
        #endif
    }
}
