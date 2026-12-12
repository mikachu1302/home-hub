package io.github.mikachu1302.homehub.core

import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.abs
import kotlin.math.roundToLong

/** The app's sections. The menu is the start screen; the others open full screen. */
enum class Section { MENU, SWITCHES, AMP, TV, TV_IR, HDMI, SETTINGS, PAGE }

/** The sections the menu lists, in the default order, with their default titles. */
val MENU_SECTIONS = listOf(Section.SWITCHES, Section.AMP, Section.TV, Section.TV_IR, Section.HDMI)

fun defaultTitle(section: Section): String = when (section) {
    Section.SWITCHES -> "Switches"
    Section.AMP -> "Amplifier"
    Section.TV -> "Android TV"
    Section.TV_IR -> "TV"
    Section.HDMI -> "HDMI Switch"
    Section.SETTINGS -> "Settings"
    Section.MENU -> "Home Hub"
    Section.PAGE -> "Page"
}

/** The menu sections in the user's order (ids are `Section` names; unknown ids are ignored, new sections come last). */
fun menuSections(order: List<String>): List<Section> = sortByOrder(MENU_SECTIONS, { it.name }, order)

/** The user's title for [section], or the default when none is set. */
fun sectionTitle(section: Section, names: Map<String, String>): String =
    names[section.name]?.trim()?.takeIf { it.isNotEmpty() } ?: defaultTitle(section)

/** How the Switches page lists the outputs. */
enum class SwitchView { ROOMS, ALL }

/** How big the Switches page draws an output: a full-width row, or a compact card two to a row. */
enum class SwitchLayout { LIST, GRID }

/**
 * The two looks, taken over from tv-remote (docs/DESIGN.md). Layout stays the same; shapes, borders, fonts and glow
 * differ. Entry names are stored and shared (`prefs.style`), so they never change.
 */
enum class UiStyle(val label: String, val blurb: String) {
    Crt("Neon CRT", "Square, glowing, scanlines"),
    Glass("Glass", "Round, soft, dial"),
}

/**
 * The corners of keys, panes and chips. [Auto] follows the style (square for Neon CRT, round for Glass). The [id] is
 * stored and shared (`prefs.corners`), so it never changes.
 */
enum class Corners(val id: String, val label: String) {
    Auto("auto", "Auto"),
    Round("round", "Round"),
    Square("square", "Square"),
    ;

    companion object {
        /** Unknown or missing → [Auto]. */
        fun byId(id: String?): Corners = entries.firstOrNull { it.id == id } ?: Auto
    }
}

/** The screen behind the pages: the style's own soft colour glows, the palette's flat colour, or black (OLED). */
enum class Backdrop(val id: String, val label: String) {
    Glow("glow", "Glow"),
    Plain("plain", "Plain"),
    Black("black", "Black"),
    ;

    companion object {
        /** Unknown or missing → [Glow]. */
        fun byId(id: String?): Backdrop = entries.firstOrNull { it.id == id } ?: Glow
    }
}

/** How tall the keys are: [scale] times the usual height. */
enum class KeySize(val id: String, val label: String, val scale: Float) {
    Small("small", "Small", 0.88f),
    Normal("normal", "Normal", 1f),
    Large("large", "Large", 1.14f),
    ;

    companion object {
        /** Unknown or missing → [Normal]. */
        fun byId(id: String?): KeySize = entries.firstOrNull { it.id == id } ?: Normal
    }
}

/** The size of all text in the app (on top of the phone's own font size): [scale] times the usual size. */
enum class TextSize(val id: String, val label: String, val scale: Float) {
    Small("small", "Small", 0.9f),
    Normal("normal", "Normal", 1f),
    Large("large", "Large", 1.15f),
    ;

    companion object {
        /** Unknown or missing → [Normal]. */
        fun byId(id: String?): TextSize = entries.firstOrNull { it.id == id } ?: Normal
    }
}

/** Look and colours, a preference ([Preferences]). [palette] is a palette id; an unknown one shows the default. */
data class Appearance(
    val style: UiStyle = UiStyle.Crt,
    val palette: String = "neon",
    /** Scanlines over the CRT style. */
    val scanlines: Boolean = true,
    val corners: Corners = Corners.Auto,
    val backdrop: Backdrop = Backdrop.Glow,
    val keySize: KeySize = KeySize.Normal,
    val textSize: TextSize = TextSize.Normal,
)

/** The user's settings for one output (channel). Blank means "not set"; [icon] is an [OutputIcon] id. */
data class OutputPrefs(val name: String = "", val room: String = "", val icon: String = "")

/**
 * The icons an output can have, to tell outputs apart at a glance (colour alone never carries meaning).
 * The [id] is what is stored and shared; unknown ids fall back to [GENERIC].
 */
enum class OutputIcon(val id: String, val label: String) {
    GENERIC("generic", "Switch"),
    CEILING("ceiling", "Ceiling light"),
    LAMP("lamp", "Lamp"),
    STRIP("strip", "LED strip"),
    SOCKET("socket", "Socket"),
    FAN("fan", "Fan"),
    HEATER("heater", "Heater"),
    MEDIA("media", "TV / media"),
    ;

    companion object {
        fun fromId(id: String): OutputIcon = entries.firstOrNull { it.id == id } ?: GENERIC
    }
}

/**
 * A Shelly the user has found. [address] is kept so the device also works through the VPN, where mDNS
 * names do not resolve. [outputs] holds the user's settings per channel.
 */
data class SavedDevice(
    val id: String,
    val address: String,
    val app: String,
    val gen: Int,
    val channels: Int,
    val outputs: Map<Int, OutputPrefs> = emptyMap(),
) {
    fun prefsOf(channel: Int): OutputPrefs = outputs[channel] ?: OutputPrefs()

    fun nameOf(channel: Int): String =
        prefsOf(channel).name.trim().takeIf { it.isNotEmpty() }
            ?: if (channels > 1) "$app · ${channel + 1}" else app

    fun roomOf(channel: Int): String = prefsOf(channel).room.trim()

    fun iconOf(channel: Int): OutputIcon = OutputIcon.fromId(prefsOf(channel).icon)

    fun withPrefs(channel: Int, prefs: OutputPrefs): SavedDevice = copy(outputs = outputs + (channel to prefs))
}

/** Timer presets offered in the editor, in seconds. */
val DELAY_PRESETS = listOf(60.0, 300.0, 420.0, 900.0, 1800.0, 3600.0, 7200.0)

/** "45 s", "7 min", "1 min 30 s", "2 h", "1 h 30 min" (spec/fixtures/delay-format.json). */
fun formatDelay(seconds: Double): String {
    val total = if (seconds.isFinite()) seconds.roundToLong().coerceAtLeast(0) else 0L
    if (total == 0L) return "0 s"
    val h = total / 3600
    val m = total % 3600 / 60
    val s = total % 60
    return listOfNotNull(
        h.takeIf { it > 0 }?.let { "$it h" },
        m.takeIf { it > 0 }?.let { "$it min" },
        s.takeIf { it > 0 }?.let { "$it s" },
    ).joinToString(" ")
}

/**
 * "7.6 W"; whole numbers below 10000 without decimals ("0 W"). Rounded through whole tenths, half a tenth up, so every
 * platform shows the same digits (spec/fixtures/watts-format.json).
 */
fun formatWatts(watts: Double): String {
    if (watts == Math.floor(watts) && abs(watts) < 10_000) return "${watts.toLong()} W"
    val tenths = Math.round(watts * 10) // NaN gives 0, huge values saturate
    return (if (tenths < 0) "-" else "") + "${abs(tenths) / 10}.${abs(tenths) % 10} W"
}

/** Merges newly found devices into the saved list: keeps the user's settings, updates address and channel count. */
fun mergeDevices(saved: List<SavedDevice>, found: List<SavedDevice>): List<SavedDevice> {
    val byId = saved.associateBy { it.id }.toMutableMap()
    for (f in found) {
        val old = byId[f.id]
        byId[f.id] = old?.copy(address = f.address, app = f.app, gen = f.gen, channels = f.channels) ?: f
    }
    return byId.values.sortedWith(compareBy({ it.app }, { it.id }))
}

/** Every room name in use, without duplicates (case-insensitive, first spelling wins), sorted. */
fun roomsInUse(devices: List<SavedDevice>): List<String> =
    devices.flatMap { d -> (0 until d.channels).map { d.roomOf(it) } }
        .filter { it.isNotEmpty() }
        .distinctBy { it.lowercase() }
        .sortedBy { it.lowercase() }

/** A room heading with its items; [room] is null for the "Other" group (no room set). */
data class RoomGroup<T>(val room: String?, val items: List<T>)

/**
 * Groups [items] by room. Rooms follow [roomOrder] (case-insensitive); rooms not in it come next, alphabetically;
 * the same room however it is capitalised (first spelling wins); items keep their order inside a room; items
 * without a room last (spec/fixtures/room-grouping.json).
 */
fun <T> groupByRoom(items: List<T>, roomOf: (T) -> String, roomOrder: List<String> = emptyList()): List<RoomGroup<T>> {
    val rank = firstIndexes(roomOrder.map { it.trim().lowercase() })
    val withRoom = items.filter { roomOf(it).trim().isNotEmpty() }
    val groups = withRoom.groupBy { roomOf(it).trim().lowercase() }
        .map { (_, list) -> RoomGroup<T>(roomOf(list.first()).trim(), list) }
        .sortedWith(compareBy({ rank[it.room!!.lowercase()] ?: Int.MAX_VALUE }, { it.room!!.lowercase() }))
    val rest = items.filter { roomOf(it).trim().isEmpty() }
    return if (rest.isEmpty()) groups else groups + RoomGroup(null, rest)
}

/** The key an output is ordered and shared by. */
fun outputKey(deviceId: String, channel: Int): String = "$deviceId/$channel"

/** Each value's first position in [list] (a value listed twice counts where it first appears). */
private fun firstIndexes(list: List<String>): Map<String, Int> {
    val rank = HashMap<String, Int>()
    list.forEachIndexed { i, v -> rank.putIfAbsent(v, i) }
    return rank
}

/** [items] in the saved [order] (by key); items not in it keep their relative order and come last. */
fun <T> sortByOrder(items: List<T>, keyOf: (T) -> String, order: List<String>): List<T> {
    val rank = firstIndexes(order)
    return items.withIndex()
        .sortedWith(compareBy({ rank[keyOf(it.value)] ?: Int.MAX_VALUE }, { it.index }))
        .map { it.value }
}

/** [list] with the element at [from] moved by [delta] places (clamped to the ends). */
fun <T> moved(list: List<T>, from: Int, delta: Int): List<T> {
    if (from !in list.indices) return list
    val to = (from + delta).coerceIn(0, list.lastIndex)
    if (to == from) return list
    return list.toMutableList().apply { add(to, removeAt(from)) }
}

object DeviceJson {
    fun encode(devices: List<SavedDevice>): String = JSONArray().apply {
        devices.forEach { d ->
            put(
                JSONObject()
                    .put("id", d.id)
                    .put("address", d.address)
                    .put("app", d.app)
                    .put("gen", d.gen)
                    .put("channels", d.channels)
                    .put(
                        "outputs",
                        JSONObject().apply {
                            d.outputs.forEach { (ch, p) -> put(ch.toString(), JSONObject().put("name", p.name).put("room", p.room).put("icon", p.icon)) }
                        },
                    ),
            )
        }
    }.toString()

    fun decode(text: String?): List<SavedDevice> {
        if (text.isNullOrBlank()) return emptyList()
        val arr = try {
            JSONArray(text)
        } catch (_: org.json.JSONException) {
            return emptyList()
        }
        return (0 until arr.length()).mapNotNull { i ->
            val o = arr.optJSONObject(i) ?: return@mapNotNull null
            SavedDevice(
                id = o.optString("id").ifEmpty { return@mapNotNull null },
                address = o.optString("address").ifEmpty { return@mapNotNull null },
                app = o.optString("app"),
                gen = o.optInt("gen", 2),
                channels = o.optInt("channels", 1).coerceAtLeast(0),
                outputs = decodeOutputs(o),
            )
        }
    }

    private fun decodeOutputs(o: JSONObject): Map<Int, OutputPrefs> {
        o.optJSONObject("outputs")?.let { outs ->
            return outs.keys().asSequence().mapNotNull { k ->
                val ch = k.toIntOrNull() ?: return@mapNotNull null
                val p = outs.optJSONObject(k) ?: return@mapNotNull null
                ch to OutputPrefs(p.optString("name"), p.optString("room"), p.optString("icon"))
            }.toMap()
        }
        // First version stored only names: {"names": {"0": "Lamp"}}.
        val names = o.optJSONObject("names") ?: return emptyMap()
        return names.keys().asSequence()
            .mapNotNull { k -> k.toIntOrNull()?.let { it to OutputPrefs(name = names.optString(k)) } }
            .toMap()
    }
}
