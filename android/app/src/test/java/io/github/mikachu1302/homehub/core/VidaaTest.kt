package io.github.mikachu1302.homehub.core

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.File
import java.util.Base64

/** The Hisense TV's protocol core against spec/fixtures/vidaa.json (made-up values; the Swift core runs the same file). */
class VidaaTest {
    private val all = JSONObject(File(System.getProperty("fixtures") ?: error("fixtures system property not set"), "vidaa.json").readText())

    private fun cases(name: String, from: JSONObject = all): List<JSONObject> = from.getJSONArray(name).let { a ->
        assertTrue("$name has no cases", a.length() > 0)
        (0 until a.length()).map { a.getJSONObject(it) }
    }

    private fun strings(a: JSONArray) = (0 until a.length()).map { a.getString(it) }
    private fun JSONObject.text(key: String): String? = if (isNull(key)) null else getString(key)
    private fun hex(s: String) = s.chunked(2).map { it.toInt(16).toByte() }.toByteArray()
    private fun hex(b: ByteArray) = b.joinToString("") { "%02x".format(it) }
    private fun b64(b: ByteArray) = Base64.getEncoder().encodeToString(b)

    @Test
    fun mac() = cases("mac").forEach { assertEquals(it.getString("input"), it.text("expected"), vidaaMac(it.getString("input"))) }

    @Test
    fun protocol() = cases("protocol").forEach { c ->
        val version = vidaaProtocol(c.getString("input"))
        assertEquals(c.getString("name"), if (c.isNull("expected")) null else c.getInt("expected"), version)
        assertEquals(c.getString("name"), strings(c.getJSONArray("auth")), vidaaAuthOrder(version).map { it.id })
    }

    @Test
    fun login() = cases("login").forEach { c ->
        val auth = VidaaAuth.entries.first { it.id == c.getString("auth") }
        assertEquals(
            VidaaLogin(c.getString("clientId"), c.getString("username"), c.getString("password")),
            vidaaLogin(c.getString("client"), c.getLong("time"), auth),
        )
    }

    @Test
    fun newClient() {
        assertEquals("02:EF:CD:AB:89:67", newVidaaClient { 0x0123456789ABCDEFL })
        assertEquals(newVidaaClient { -1 }, vidaaMac(newVidaaClient { -1 }))
    }

    @Test
    fun mqttEncode() = cases("encode", all.getJSONObject("mqtt")).forEach { c ->
        val bytes = when (c.getString("packet")) {
            "connect" -> Mqtt.connect(c.getString("clientId"), c.getString("username"), c.getString("password"), c.getInt("keepAlive"))
            "subscribe" -> Mqtt.subscribe(c.getInt("id"), c.getString("topic"))
            "publish" -> Mqtt.publish(c.getString("topic"), c.getString("payload"))
            "ping" -> Mqtt.PINGREQ
            else -> Mqtt.DISCONNECT
        }
        assertEquals(c.getString("name"), c.getString("expected"), hex(bytes))
    }

    @Test
    fun mqttDecode() = cases("decode", all.getJSONObject("mqtt")).forEach { c ->
        val name = c.getString("name")
        val reader = MqttReader()
        val got = try {
            strings(c.getJSONArray("chunks")).flatMap { reader.feed(hex(it)) }
        } catch (_: MqttException) {
            assertTrue("$name: unexpected error", c.optBoolean("error"))
            return@forEach
        }
        if (c.optBoolean("error")) fail("$name: expected an error")
        val want = c.getJSONArray("expected").let { a -> (0 until a.length()).map { a.getJSONObject(it) } }.map { e ->
            when (e.getString("type")) {
                "connack" -> MqttPacket.ConnAck(e.getInt("code"))
                "publish" -> MqttPacket.Publish(e.getString("topic"), e.getString("payload"))
                "suback" -> MqttPacket.SubAck
                "pingresp" -> MqttPacket.PingResp
                else -> null
            }
        }
        assertEquals(name, want, got.map { if (it is MqttPacket.Other) null else it })
    }

    @Test
    fun mqttLongPacket() {
        // 200 bytes of payload need a two-byte length; the reader takes it back apart byte by byte.
        val packet = Mqtt.publish("/t", "x".repeat(200))
        assertEquals("30cc0100022f", hex(packet.copyOfRange(0, 6)))
        val reader = MqttReader()
        val got = packet.flatMap { reader.feed(byteArrayOf(it)) }
        assertEquals(listOf(MqttPacket.Publish("/t", "x".repeat(200))), got)
    }

    @Test
    fun state() = cases("state").forEach { c ->
        var state = VidaaTvState()
        c.getJSONArray("messages").let { a -> (0 until a.length()).map { a.getJSONObject(it) } }
            .forEach { state = state.apply(it.getString("topic"), it.getString("payload")) }
        val e = c.getJSONObject("expected")
        val sources = e.optJSONArray("sources")?.let { a -> (0 until a.length()).map { a.getJSONObject(it) } }.orEmpty()
        val want = VidaaTvState(
            on = if (e.has("on")) e.getBoolean("on") else null,
            sourceId = e.optString("sourceId").ifEmpty { null },
            showing = e.optString("showing").ifEmpty { null },
            volume = if (e.has("volume")) e.getInt("volume") else null,
            muted = if (e.has("muted")) e.getBoolean("muted") else null,
            sources = sources.map { VidaaSource(it.getString("id"), it.getString("name"), it.getString("displayName")) },
        )
        assertEquals(c.getString("name"), want, state)
        assertEquals(c.getString("name"), sources.map { it.getString("label") }, state.sources.map { it.label })
    }

    @Test
    fun pin() = cases("pin").forEach { c ->
        assertEquals(c.toString(), if (c.isNull("expected")) null else c.getBoolean("expected"), vidaaPinAccepted(c.getString("topic"), c.getString("payload")))
    }

    @Test
    fun pinPayload() = cases("pinPayload").forEach { assertEquals(it.getString("input"), it.text("expected"), VidaaTopics.pinPayload(it.getString("input"))) }

    @Test
    fun token() = cases("token").forEach { c ->
        val got = vidaaToken(c.getString("topic"), c.getString("payload"), c.getLong("now"))
        val want = c.optJSONObject("expected")?.let { VidaaToken(it.getString("access"), it.getString("refresh"), it.getLong("accessUntil"), it.getLong("refreshUntil")) }
        assertEquals(c.getString("name"), want, got)
    }

    @Test
    fun tokenState() = cases("tokenState").forEach { c ->
        val pairing = VidaaPairing("c", "u", VidaaToken("a", c.getString("refresh"), c.getLong("accessUntil"), c.getLong("refreshUntil")), "00")
        assertEquals(c.getString("name"), c.getString("expected"), pairing.tokenState(c.getLong("now")).name.lowercase())
    }

    @Test
    fun identity() = cases("identity").forEach { c ->
        val name = c.getString("name")
        try {
            val id = VidaaIdentity.fromPem(c.getString("input"))
            if (c.has("error")) fail("$name: expected an error")
            val e = c.getJSONObject("expected")
            assertEquals(name, e.getString("cert"), b64(id.certificate))
            assertEquals(name, e.getString("key"), b64(id.key))
        } catch (ex: VidaaException) {
            assertEquals(name, c.text("error"), ex.message)
        }
    }

    @Test
    fun der() = cases("der").forEach { c ->
        val got = Der.rsaFromPkcs8(Base64.getDecoder().decode(c.getString("input")))
        assertEquals(c.getString("name"), c.text("expected"), got?.let(::b64))
        if (got != null) assertEquals(c.getString("name"), c.getString("input"), b64(Der.pkcs8FromRsa(got)))
    }

    @Test
    fun storedFormsRoundTrip() {
        val pairing = VidaaPairing("02:00:00:AA:BB:01\$his\$20738C_vidaacommon_001", "his\$1", VidaaToken("made-up-access", "made-up-refresh", 10, 20), "ab12")
        assertEquals(pairing, VidaaPairing.fromJson(pairing.toJson()))
        assertNull(VidaaPairing.fromJson("""{"clientId":"c","username":"u","access":"a"}"""))
        assertNull(VidaaPairing.fromJson("nonsense"))
        assertNull(VidaaPairing.fromJson(null))
        val identity = VidaaIdentity(byteArrayOf(1, 2, 3), byteArrayOf(4, 5))
        val back = VidaaIdentity.fromJson(identity.toJson())!!
        assertEquals(listOf(b64(identity.certificate), b64(identity.key)), listOf(b64(back.certificate), b64(back.key)))
        assertNull(VidaaIdentity.fromJson("{}"))
        // Credentials never show up in a log line.
        assertTrue("made-up" !in pairing.toString() && "made-up" !in pairing.token.toString())
    }

    @Test
    fun topicsAndPayloads() {
        val t = VidaaTopics("c\$1")
        assertEquals("/remoteapp/tv/remote_service/c\$1/actions/sendkey", t.sendKey)
        assertEquals("/remoteapp/tv/platform_service/c\$1/data/gettoken", t.getToken)
        assertEquals("/remoteapp/tv/ui_service/c\$1/actions/changesource", t.changeSource)
        assertEquals(7, t.subscriptions.size)
        assertTrue("/remoteapp/mobile/c\$1/platform_service/data/tokenissuance" in t.subscriptions)
        assertEquals("""{"sourceid":"HDMI2"}""", VidaaTopics.sourcePayload("HDMI2"))
        assertEquals("""{"refreshtoken":""}""", VidaaTopics.tokenPayload(""))
        assertEquals("KEY_RETURNS", VidaaKey.BACK.code)
    }
}
