package io.github.mikachu1302.homehub.core

import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener
import java.security.MessageDigest
import java.util.Base64

/**
 * The Hisense TV's own remote protocol (VIDAA): MQTT over TLS on port 36669, the same the Hisense app speaks
 * (docs/PROTOCOLS.md, "Hisense TV"). This file is the pure part: the login, the topics, the keys, what the TV's messages
 * mean and what is stored. Cases: spec/fixtures/vidaa.json (made-up values).
 */
const val VIDAA_PORT = 36669

/** The TV's UPnP description (plain HTTP): it names the protocol version, which decides the login scheme. */
const val VIDAA_INFO_PORT = 38400
const val VIDAA_INFO_PATH = "/MediaServer/rendererdevicedesc.xml"

/** A message for the user. */
class VidaaException(message: String) : Exception(message)

/** The login scheme, by the TV's protocol version. [id] is stored, so it never changes. */
enum class VidaaAuth(val id: String) { LEGACY("legacy"), MIDDLE("middle"), MODERN("modern") }

/** `transport_protocol=3290` (or `<transport_protocol>3290<`) in the TV's UPnP description; null when it has none. */
fun vidaaProtocol(description: String): Int? =
    Regex("""transport_protocol\s*(?:[=:>])\s*(\d{1,9})""", RegexOption.IGNORE_CASE).find(description)?.groupValues?.get(1)?.toIntOrNull()

/** The schemes to try, in order: the one for [protocol], or all three (newest first) when the TV did not say. */
fun vidaaAuthOrder(protocol: Int?): List<VidaaAuth> = when {
    protocol == null -> listOf(VidaaAuth.MODERN, VidaaAuth.MIDDLE, VidaaAuth.LEGACY)
    protocol >= 3290 -> listOf(VidaaAuth.MODERN)
    protocol >= 3000 -> listOf(VidaaAuth.MIDDLE)
    else -> listOf(VidaaAuth.LEGACY)
}

/** A MAC address as `AA:BB:CC:DD:EE:FF` (the login depends on the exact spelling), or null when [text] is none. */
fun vidaaMac(text: String): String? {
    val t = text.trim()
    if (!Regex("""[0-9A-Fa-f]{2}([:-]?[0-9A-Fa-f]{2}){5}""").matches(t)) return null
    return t.filter { it != ':' && it != '-' }.uppercase().chunked(2).joinToString(":")
}

/** An id for this phone as a client of the TV: shaped like a (locally administered) MAC address, made at pairing. */
fun newVidaaClient(random: () -> Long): String {
    val r = random()
    return "02:" + (0 until 5).joinToString(":") { "%02X".format((r shr (8 * it)) and 0xFF) }
}

/** The MQTT login. A credential: never logged. */
data class VidaaLogin(val clientId: String, val username: String, val password: String) {
    override fun toString() = "VidaaLogin($clientId, ***)"
}

private const val PATTERN = "38D65DC30F45109A369A86FCE866A85B"
private const val TIME_XOR = 0x5698_1477_2b03_a968L

private fun md5Upper(s: String): String =
    MessageDigest.getInstance("MD5").digest(s.toByteArray()).joinToString("") { "%02X".format(it) }

/**
 * The login for a first connection (pairing), derived from the client's id [client] (`AA:BB:CC:DD:EE:FF`) and the time
 * in seconds, as Hisense's app does (worked out by the `vidaa-control` project). After pairing the password is the
 * token the TV issued ([VidaaPairing]).
 */
fun vidaaLogin(client: String, time: Long, auth: VidaaAuth): VidaaLogin {
    val race = md5Upper("$PATTERN$$client").take(6)
    val username = if (auth == VidaaAuth.LEGACY) "his$$time" else "his$" + (time xor TIME_XOR)
    val suffix = if (auth == VidaaAuth.MODERN) "h!i@s#\$v%i^d&a*a" else "h*i&s%e!r^v0i1c9"
    val remainder = time.toString().sumOf { it.digitToIntOrNull() ?: 0 } % 10
    val value = md5Upper("his$remainder$suffix").take(6)
    return VidaaLogin("$client\$his$${race}_vidaacommon_001", username, md5Upper("$time$$value"))
}

/** The topics of one client. Commands go to `/remoteapp/tv/…`, answers and broadcasts come on `/remoteapp/mobile/…`. */
class VidaaTopics(val clientId: String) {
    private fun action(service: String, name: String) = "/remoteapp/tv/$service/$clientId/actions/$name"
    private fun data(service: String, name: String) = "/remoteapp/mobile/$clientId/$service/data/$name"

    val sendKey = action("remote_service", "sendkey")
    /** Asks the TV to show its pairing PIN. */
    val connect = action("ui_service", "vidaa_app_connect")
    val authCode = action("ui_service", "authenticationcode")
    val authClose = action("ui_service", "authenticationcodeclose")
    val getToken = "/remoteapp/tv/platform_service/$clientId/data/gettoken"
    val getState = action("ui_service", "gettvstate")
    val getVolume = action("platform_service", "getvolume")
    val sourceList = action("ui_service", "sourcelist")
    val changeSource = action("ui_service", "changesource")

    /** What the client subscribes to after connecting. */
    val subscriptions = listOf(
        STATE, VOLUME, VOLUME_CHANGE,
        data("ui_service", "sourcelist"),
        data("ui_service", "authentication"),
        data("ui_service", "authenticationcode"),
        data("platform_service", "tokenissuance"),
    )

    companion object {
        const val STATE = "/remoteapp/mobile/broadcast/ui_service/state"
        const val VOLUME = "/remoteapp/mobile/broadcast/ui_service/volume"
        const val VOLUME_CHANGE = "/remoteapp/mobile/broadcast/platform_service/actions/volumechange"

        /** The payload of [connect]. */
        const val CONNECT_PAYLOAD = """{"app_version":2,"connect_result":0,"device_type":"Mobile App"}"""

        /** The PIN goes as a number, not as text. */
        fun pinPayload(pin: String): String? = pin.trim().takeIf { Regex("""\d{4}""").matches(it) }?.let { """{"authNum":${it.toInt()}}""" }

        /** Asks for a token: the first one after the PIN ([refreshToken] blank), or a new one for a refresh token. */
        fun tokenPayload(refreshToken: String): String = JSONObject().put("refreshtoken", refreshToken).toString()

        /** The TV's own input id, as its source list gives it (`HDMI2`); never a number. */
        fun sourcePayload(sourceId: String): String = JSONObject().put("sourceid", sourceId).toString()
    }
}

/** The remote keys the app sends ([code] is the payload of `sendkey`). */
enum class VidaaKey(val code: String, val label: String) {
    POWER("KEY_POWER", "Power"),
    UP("KEY_UP", "Up"),
    DOWN("KEY_DOWN", "Down"),
    LEFT("KEY_LEFT", "Left"),
    RIGHT("KEY_RIGHT", "Right"),
    OK("KEY_OK", "OK"),
    BACK("KEY_RETURNS", "Back"),
    HOME("KEY_HOME", "Home"),
    MENU("KEY_MENU", "Menu"),
    /** Closes a menu; the TV then announces its input again. */
    EXIT("KEY_EXIT", "Exit"),
    /** Opens the TV's input menu (`KEY_SOURCE` does nothing on the tested TV). */
    INPUT("KEY_INPUT", "Input"),
    VOLUME_UP("KEY_VOLUMEUP", "Volume up"),
    VOLUME_DOWN("KEY_VOLUMEDOWN", "Volume down"),
    MUTE("KEY_MUTE", "Mute"),
}

/** One of the TV's inputs. [displayName] is the label the user set on the TV ("Console"); [name] the plain one. */
data class VidaaSource(val id: String, val name: String, val displayName: String) {
    /** What the app shows: the user's label, else the plain name. The tuner's label ends in "▶" on the TV; not here. */
    val label: String get() = vidaaLabel(displayName, name).ifEmpty { id }
}

fun vidaaLabel(displayName: String, name: String): String =
    displayName.trim().removeSuffix("▶").trim().ifEmpty { name.trim() }

/** A JSON value from a payload; the TV sometimes wraps its JSON in a JSON string. */
private fun json(payload: String): Any? {
    val v = runCatching { JSONTokener(payload).nextValue() }.getOrNull()
    return if (v is String) runCatching { JSONTokener(v).nextValue() }.getOrNull() else v
}

/** The TV's inputs from a `sourcelist` answer, numbered ones in port order; entries without an id are dropped. */
fun vidaaSources(payload: String): List<VidaaSource> {
    val a = json(payload) as? JSONArray ?: return emptyList()
    return inPortOrder((0 until a.length()).mapNotNull { i ->
        val o = a.optJSONObject(i) ?: return@mapNotNull null
        val id = o.optString("sourceid").trim().takeIf { it.isNotEmpty() } ?: return@mapNotNull null
        VidaaSource(id, o.optString("sourcename").trim(), o.optString("displayname").trim())
    }.distinctBy { it.id })
}

/** An id that ends in a number (`HDMI2`): what stands before it, and the number. Null for any other id. */
private fun numberedId(id: String): Pair<String, Int>? {
    val digits = id.takeLastWhile { it in '0'..'9' }
    if (digits.isEmpty() || digits.length > 6) return null
    return id.dropLast(digits.length) to digits.toInt()
}

/**
 * The TV lists its HDMI ports in an order of its own (`HDMI2` before `HDMI1` on the tested TV). Inputs that differ
 * only in their number are put in the order of that number, in the places they already had; the rest stays.
 */
private fun inPortOrder(sources: List<VidaaSource>): List<VidaaSource> {
    val out = sources.toMutableList()
    sources.withIndex()
        .mapNotNull { (i, s) -> numberedId(s.id)?.let { Triple(i, it.first, it.second) } }
        .groupBy { it.second }
        .values.forEach { group ->
            val sorted = group.sortedBy { it.third }
            group.forEachIndexed { n, slot -> out[slot.first] = sources[sorted[n].first] }
        }
    return out
}

/**
 * What the TV last reported; null = not reported yet. Nothing here is assumed from a key the app sent (AGENTS.md:
 * show real state).
 */
data class VidaaTvState(
    /** False while the TV is in quick-start standby (screen dark, network still up); true after any other state. */
    val on: Boolean? = null,
    /** The input in use; null while an app or the tuner is on screen, or nothing was reported. */
    val sourceId: String? = null,
    /** What is on screen, for the status line: the input's label or the app's name. */
    val showing: String? = null,
    val volume: Int? = null,
    val muted: Boolean? = null,
    val sources: List<VidaaSource> = emptyList(),
) {
    /** The state after the TV's message [payload] on [topic]; messages that say nothing about it change nothing. */
    fun apply(topic: String, payload: String): VidaaTvState = when {
        topic == VidaaTopics.STATE -> (json(payload) as? JSONObject)?.let(::state) ?: this
        topic == VidaaTopics.VOLUME || topic == VidaaTopics.VOLUME_CHANGE -> (json(payload) as? JSONObject)?.let(::volume) ?: this
        topic.endsWith("/ui_service/data/sourcelist") -> vidaaSources(payload).takeIf { it.isNotEmpty() }?.let { copy(sources = it) } ?: this
        else -> this
    }

    private fun state(o: JSONObject): VidaaTvState = when (val type = o.optString("statetype")) {
        "" -> this
        "fake_sleep_0" -> copy(on = false)
        "sourceswitch" -> {
            val id = o.optString("sourceid").trim()
            copy(on = true, sourceId = id.ifEmpty { null }, showing = vidaaLabel(o.optString("displayname"), o.optString("sourcename")).ifEmpty { id }.ifEmpty { null })
        }
        // An app or the tuner took the screen: no input is "in use" any more.
        "app", "livetv", "mediadmp" -> copy(on = true, sourceId = null, showing = o.optString("name").trim().ifEmpty { if (type == "livetv") "Live TV" else null })
        // Menus over the picture (remote_launcher: the input menu) and anything else: the TV is on, the rest stays.
        else -> copy(on = true)
    }

    /** `volume_type` 0 carries the level, 2 the mute state (1 = muted). */
    private fun volume(o: JSONObject): VidaaTvState {
        if (!o.has("volume_value")) return this
        val value = o.optInt("volume_value", -1)
        return when (o.optInt("volume_type", 0)) {
            0 -> if (value in 0..100) copy(volume = value) else this
            2 -> copy(muted = value == 1)
            else -> this
        }
    }
}

/** The TV's answer to the PIN: true = accepted, false = refused, null = [topic] is not that answer. */
fun vidaaPinAccepted(topic: String, payload: String): Boolean? {
    if (!topic.endsWith("/ui_service/data/authentication") && !topic.endsWith("/ui_service/data/authenticationcode")) return null
    val o = json(payload) as? JSONObject ?: return null
    return if (o.has("result")) o.optInt("result", 0) == 1 else null
}

/** The tokens the TV issued; times are seconds since 1970. Credentials: stored encrypted, never logged or shared. */
data class VidaaToken(val access: String, val refresh: String, val accessUntil: Long, val refreshUntil: Long) {
    override fun toString() = "VidaaToken(***)"
}

/** The tokens from a `tokenissuance` message received at [now]; null when [topic] or the payload is something else. */
fun vidaaToken(topic: String, payload: String, now: Long): VidaaToken? {
    if (!topic.endsWith("/platform_service/data/tokenissuance")) return null
    val o = json(payload) as? JSONObject ?: return null
    val access = o.optString("accesstoken").takeIf { it.isNotEmpty() } ?: return null
    val day = 24 * 60 * 60L
    return VidaaToken(
        access, o.optString("refreshtoken"),
        now + o.optInt("accesstoken_duration_day", 7).coerceIn(0, 3650) * day,
        now + o.optInt("refreshtoken_duration_day", 30).coerceIn(0, 3650) * day,
    )
}

/** Which password a paired client connects with. */
enum class VidaaTokenState {
    /** The access token. */
    VALID,
    /** The refresh token, then ask for new tokens. */
    REFRESH,
    /** Both ran out: pair again. */
    EXPIRED,
}

/**
 * This phone's pairing with the TV: the login it paired with, the tokens, and the TV's certificate ([pin], SHA-256,
 * hex) so that only that TV is talked to afterwards. Stored encrypted; never shared (docs/SHARING.md).
 */
data class VidaaPairing(val clientId: String, val username: String, val token: VidaaToken, val pin: String) {
    /** A token counts as run out five minutes early. */
    fun tokenState(now: Long): VidaaTokenState = when {
        now <= token.accessUntil - 300 -> VidaaTokenState.VALID
        token.refresh.isNotEmpty() && now <= token.refreshUntil - 300 -> VidaaTokenState.REFRESH
        else -> VidaaTokenState.EXPIRED
    }

    override fun toString() = "VidaaPairing($clientId, ***)"

    fun toJson(): String = JSONObject()
        .put("clientId", clientId).put("username", username)
        .put("access", token.access).put("refresh", token.refresh)
        .put("accessUntil", token.accessUntil).put("refreshUntil", token.refreshUntil)
        .put("pin", pin)
        .toString()

    companion object {
        /** Null when anything needed is missing. */
        fun fromJson(text: String?): VidaaPairing? {
            val o = runCatching { JSONObject(text ?: return null) }.getOrNull() ?: return null
            val clientId = o.optString("clientId")
            val username = o.optString("username")
            val access = o.optString("access")
            val pin = o.optString("pin")
            if (clientId.isEmpty() || username.isEmpty() || access.isEmpty() || pin.isEmpty()) return null
            return VidaaPairing(clientId, username, VidaaToken(access, o.optString("refresh"), o.optLong("accessUntil"), o.optLong("refreshUntil")), pin)
        }
    }
}

/**
 * The client certificate and its private key the TV asks for (Hisense's own, imported by the user from a file; it is
 * never part of the app or the repo, AGENTS.md). [certificate] is DER, [key] PKCS#8 DER. A credential.
 */
class VidaaIdentity(val certificate: ByteArray, val key: ByteArray) {
    override fun toString() = "VidaaIdentity(***)"

    fun toJson(): String = JSONObject()
        .put("cert", Base64.getEncoder().encodeToString(certificate))
        .put("key", Base64.getEncoder().encodeToString(key))
        .toString()

    companion object {
        fun fromJson(text: String?): VidaaIdentity? = runCatching {
            val o = JSONObject(text ?: return null)
            val cert = Base64.getDecoder().decode(o.getString("cert"))
            val key = Base64.getDecoder().decode(o.getString("key"))
            if (cert.isEmpty() || key.isEmpty()) null else VidaaIdentity(cert, key)
        }.getOrNull()

        /**
         * Reads PEM text holding one certificate and one private key (one file, or the two files one after the other;
         * text around the blocks is ignored). The key may be PKCS#8 (`PRIVATE KEY`) or PKCS#1 (`RSA PRIVATE KEY`).
         */
        fun fromPem(text: String): VidaaIdentity {
            val blocks = Regex("""-----BEGIN ([A-Z0-9 ]+)-----(.*?)-----END \1-----""", RegexOption.DOT_MATCHES_ALL).findAll(text)
                .map { it.groupValues[1] to runCatching { Base64.getMimeDecoder().decode(it.groupValues[2]) }.getOrDefault(ByteArray(0)) }
                .toList()
            if (blocks.any { it.first == "ENCRYPTED PRIVATE KEY" }) throw VidaaException("The private key is password-protected. Export it without a password.")
            val certs = blocks.filter { it.first == "CERTIFICATE" }
            val keys = blocks.filter { it.first == "PRIVATE KEY" || it.first == "RSA PRIVATE KEY" }
            if (certs.isEmpty() && keys.isEmpty()) throw VidaaException("No certificate found. Choose the PEM file with the certificate and its private key.")
            if (certs.isEmpty()) throw VidaaException("The private key is there, the certificate is missing. Choose both files.")
            if (keys.isEmpty()) throw VidaaException("The certificate is there, its private key is missing. Choose both files.")
            if (certs.size > 1 || keys.size > 1) throw VidaaException("More than one certificate or key. Choose one of each.")
            val (kind, key) = keys[0]
            if (certs[0].second.isEmpty() || key.isEmpty()) throw VidaaException("The file is damaged.")
            return VidaaIdentity(certs[0].second, if (kind == "RSA PRIVATE KEY") Der.pkcs8FromRsa(key) else key)
        }
    }
}

/** Just enough DER to wrap an RSA key (PKCS#1) into PKCS#8 and back; iOS wants the first, Android the second. */
object Der {
    /** `SEQUENCE { 0, SEQUENCE { rsaEncryption, NULL }, OCTET STRING { key } }`. */
    private val RSA_ALGORITHM = byteArrayOf(0x30, 0x0D, 0x06, 0x09, 0x2A, 0x86.toByte(), 0x48, 0x86.toByte(), 0xF7.toByte(), 0x0D, 0x01, 0x01, 0x01, 0x05, 0x00)

    fun pkcs8FromRsa(rsa: ByteArray): ByteArray = tlv(0x30, byteArrayOf(0x02, 0x01, 0x00) + RSA_ALGORITHM + tlv(0x04, rsa))

    /** The PKCS#1 key inside a PKCS#8 RSA key; null when [pkcs8] is not one. */
    fun rsaFromPkcs8(pkcs8: ByteArray): ByteArray? {
        val outer = read(pkcs8, 0)?.takeIf { it.tag == 0x30 } ?: return null
        val version = read(pkcs8, outer.start)?.takeIf { it.tag == 0x02 } ?: return null
        val algorithm = read(pkcs8, version.end)?.takeIf { it.tag == 0x30 } ?: return null
        if (!pkcs8.copyOfRange(version.end, algorithm.end).contentEquals(RSA_ALGORITHM)) return null
        val key = read(pkcs8, algorithm.end)?.takeIf { it.tag == 0x04 } ?: return null
        return pkcs8.copyOfRange(key.start, key.end)
    }

    private class Item(val tag: Int, val start: Int, val end: Int)

    private fun read(d: ByteArray, at: Int): Item? {
        if (at + 2 > d.size) return null
        val first = d[at + 1].toInt() and 0xFF
        var start = at + 2
        var length = first
        if (first and 0x80 != 0) {
            val n = first and 0x7F
            if (n == 0 || n > 3 || start + n > d.size) return null
            length = 0
            repeat(n) { length = (length shl 8) or (d[start++].toInt() and 0xFF) }
        }
        if (start + length > d.size) return null
        return Item(d[at].toInt() and 0xFF, start, start + length)
    }

    private fun tlv(tag: Int, content: ByteArray): ByteArray {
        val n = content.size
        val length = when {
            n < 0x80 -> byteArrayOf(n.toByte())
            n < 0x100 -> byteArrayOf(0x81.toByte(), n.toByte())
            else -> byteArrayOf(0x82.toByte(), (n shr 8).toByte(), (n and 0xFF).toByte())
        }
        return byteArrayOf(tag.toByte()) + length + content
    }
}
