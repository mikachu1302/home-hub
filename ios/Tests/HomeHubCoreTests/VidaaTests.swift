import Foundation
import XCTest
@testable import HomeHubCore

/// The Hisense TV's protocol core against spec/fixtures/vidaa.json (made-up values), as Android's VidaaTest does.
final class VidaaTests: XCTestCase {
    private let all = fixture("vidaa.json")

    private func list(_ name: String, in from: JsonObject? = nil) -> [JsonObject] {
        let found = ((from ?? all).optArray(name) ?? []).compactMap { $0 as? [String: Any] }.map(JsonObject.init)
        XCTAssertFalse(found.isEmpty, "\(name) has no cases")
        return found
    }

    private func text(_ c: JsonObject, _ key: String) -> String? { c.isNull(key) ? nil : c.optString(key) }
    private func long(_ c: JsonObject, _ key: String) -> Int64 { Int64(c.optDouble(key) ?? 0) }
    private func bytes(hex: String) -> [UInt8] {
        let chars = Array(hex)
        return stride(from: 0, to: chars.count, by: 2).map { UInt8(String(chars[$0...($0 + 1)]), radix: 16)! }
    }
    private func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02x", $0) }.joined() }
    private func b64(_ b: [UInt8]) -> String { Data(b).base64EncodedString() }

    func testMac() {
        for c in list("mac") { XCTAssertEqual(vidaaMac(c.optString("input")), text(c, "expected"), c.optString("input")) }
    }

    func testProtocol() {
        for c in list("protocol") {
            let version = vidaaProtocol(c.optString("input"))
            XCTAssertEqual(version, c.isNull("expected") ? nil : c.optInt("expected"), c.optString("name"))
            XCTAssertEqual(vidaaAuthOrder(version).map(\.id), Json.strings(c.optArray("auth")), c.optString("name"))
        }
    }

    func testLogin() {
        for c in list("login") {
            let got = vidaaLogin(client: c.optString("client"), time: long(c, "time"), auth: VidaaAuth(rawValue: c.optString("auth"))!)
            XCTAssertEqual(got, VidaaLogin(clientId: c.optString("clientId"), username: c.optString("username"), password: c.optString("password")))
        }
    }

    func testNewClient() {
        XCTAssertEqual(newVidaaClient { 0x0123456789ABCDEF }, "02:EF:CD:AB:89:67")
        XCTAssertEqual(vidaaMac(newVidaaClient { -1 }), newVidaaClient { -1 })
    }

    func testMqttEncode() {
        for c in list("encode", in: all.optObject("mqtt")) {
            let got: [UInt8]
            switch c.optString("packet") {
            case "connect": got = Mqtt.connect(clientId: c.optString("clientId"), username: c.optString("username"), password: c.optString("password"), keepAliveSeconds: c.optInt("keepAlive"))
            case "subscribe": got = Mqtt.subscribe(packetId: c.optInt("id"), topic: c.optString("topic"))
            case "publish": got = Mqtt.publish(topic: c.optString("topic"), payload: c.optString("payload"))
            case "ping": got = Mqtt.pingReq
            default: got = Mqtt.disconnect
            }
            XCTAssertEqual(hex(got), c.optString("expected"), c.optString("name"))
        }
    }

    func testMqttDecode() {
        for c in list("decode", in: all.optObject("mqtt")) {
            let name = c.optString("name")
            var reader = MqttReader()
            var got: [MqttPacket] = []
            var failed = false
            for chunk in Json.strings(c.optArray("chunks")) {
                do { got += try reader.feed(bytes(hex: chunk)) } catch { failed = true }
            }
            XCTAssertEqual(failed, c.optBool("error"), name)
            if failed { continue }
            let want = (c.optArray("expected") ?? []).compactMap { $0 as? [String: Any] }.map(JsonObject.init).map { e -> MqttPacket? in
                switch e.optString("type") {
                case "connack": return .connAck(code: e.optInt("code"))
                case "publish": return .publish(topic: e.optString("topic"), payload: e.optString("payload"))
                case "suback": return .subAck
                case "pingresp": return .pingResp
                default: return nil
                }
            }
            XCTAssertEqual(got.map { p -> MqttPacket? in if case .other = p { return nil } else { return p } }, want, name)
        }
    }

    func testMqttLongPacket() throws {
        let packet = Mqtt.publish(topic: "/t", payload: String(repeating: "x", count: 200))
        XCTAssertEqual(hex(Array(packet[0..<6])), "30cc0100022f")
        var reader = MqttReader()
        var got: [MqttPacket] = []
        for b in packet { got += try reader.feed([b]) }
        XCTAssertEqual(got, [.publish(topic: "/t", payload: String(repeating: "x", count: 200))])
    }

    func testState() {
        for c in list("state") {
            var state = VidaaTvState()
            for m in (c.optArray("messages") ?? []).compactMap({ $0 as? [String: Any] }).map(JsonObject.init) {
                state = state.apply(topic: m.optString("topic"), payload: m.optString("payload"))
            }
            let e = c.optObject("expected")!
            let sources = (e.optArray("sources") ?? []).compactMap { $0 as? [String: Any] }.map(JsonObject.init)
            let want = VidaaTvState(
                on: e.has("on") ? e.optBool("on") : nil,
                sourceId: text(e, "sourceId"), showing: text(e, "showing"),
                volume: e.has("volume") ? e.optInt("volume") : nil,
                muted: e.has("muted") ? e.optBool("muted") : nil,
                sources: sources.map { VidaaSource(id: $0.optString("id"), name: $0.optString("name"), displayName: $0.optString("displayName")) }
            )
            XCTAssertEqual(state, want, c.optString("name"))
            XCTAssertEqual(state.sources.map(\.label), sources.map { $0.optString("label") }, c.optString("name"))
        }
    }

    func testPin() {
        for c in list("pin") {
            XCTAssertEqual(vidaaPinAccepted(topic: c.optString("topic"), payload: c.optString("payload")), c.isNull("expected") ? nil : c.optBool("expected"), c.optString("payload"))
        }
        for c in list("pinPayload") { XCTAssertEqual(VidaaTopics.pinPayload(c.optString("input")), text(c, "expected"), c.optString("input")) }
    }

    func testToken() {
        for c in list("token") {
            let got = vidaaToken(topic: c.optString("topic"), payload: c.optString("payload"), now: long(c, "now"))
            let want = c.optObject("expected").map { VidaaToken(access: $0.optString("access"), refresh: $0.optString("refresh"), accessUntil: long($0, "accessUntil"), refreshUntil: long($0, "refreshUntil")) }
            XCTAssertEqual(got, want, c.optString("name"))
        }
        for c in list("tokenState") {
            let pairing = VidaaPairing(clientId: "c", username: "u", token: VidaaToken(access: "a", refresh: c.optString("refresh"), accessUntil: long(c, "accessUntil"), refreshUntil: long(c, "refreshUntil")), pin: "00")
            XCTAssertEqual(pairing.tokenState(now: long(c, "now")).rawValue, c.optString("expected"), c.optString("name"))
        }
    }

    func testIdentity() {
        for c in list("identity") {
            let name = c.optString("name")
            do {
                let id = try VidaaIdentity.fromPem(c.optString("input"))
                XCTAssertFalse(c.has("error"), "\(name): expected an error")
                let e = c.optObject("expected")
                XCTAssertEqual(b64(id.certificate), e?.optString("cert"), name)
                XCTAssertEqual(b64(id.key), e?.optString("key"), name)
            } catch {
                XCTAssertEqual((error as? VidaaError)?.message, text(c, "error"), name)
            }
        }
    }

    func testDer() {
        for c in list("der") {
            let got = Der.rsaFromPkcs8(Array(Data(base64Encoded: c.optString("input")) ?? Data()))
            XCTAssertEqual(got.map(b64), text(c, "expected"), c.optString("name"))
            if let got { XCTAssertEqual(b64(Der.pkcs8FromRsa(got)), c.optString("input"), c.optString("name")) }
        }
    }

    func testStoredFormsRoundTrip() {
        let pairing = VidaaPairing(clientId: "02:00:00:AA:BB:01$his$20738C_vidaacommon_001", username: "his$1",
                                   token: VidaaToken(access: "made-up-access", refresh: "made-up-refresh", accessUntil: 1_781_000_000, refreshUntil: 4_000_000_000), pin: "ab12")
        XCTAssertEqual(VidaaPairing.fromJson(pairing.toJson()), pairing)
        XCTAssertNil(VidaaPairing.fromJson(#"{"clientId":"c","username":"u","access":"a"}"#))
        XCTAssertNil(VidaaPairing.fromJson("nonsense"))
        XCTAssertNil(VidaaPairing.fromJson(nil))
        let identity = VidaaIdentity(certificate: [1, 2, 3], key: [4, 5])
        XCTAssertEqual(VidaaIdentity.fromJson(identity.toJson()), identity)
        XCTAssertNil(VidaaIdentity.fromJson("{}"))
        // Credentials never show up in a log line.
        XCTAssertFalse("\(pairing) \(pairing.token)".contains("made-up"))
    }

    func testTopicsAndPayloads() {
        let t = VidaaTopics("c$1")
        XCTAssertEqual(t.sendKey, "/remoteapp/tv/remote_service/c$1/actions/sendkey")
        XCTAssertEqual(t.getToken, "/remoteapp/tv/platform_service/c$1/data/gettoken")
        XCTAssertEqual(t.changeSource, "/remoteapp/tv/ui_service/c$1/actions/changesource")
        XCTAssertEqual(t.subscriptions.count, 7)
        XCTAssertTrue(t.subscriptions.contains("/remoteapp/mobile/c$1/platform_service/data/tokenissuance"))
        XCTAssertEqual(VidaaTopics.sourcePayload("HDMI2"), #"{"sourceid":"HDMI2"}"#)
        XCTAssertEqual(VidaaTopics.tokenPayload(""), #"{"refreshtoken":""}"#)
        XCTAssertEqual(VidaaKey.back.code, "KEY_RETURNS")
        XCTAssertEqual(VidaaKey.allCases.count, 14)
    }
}
