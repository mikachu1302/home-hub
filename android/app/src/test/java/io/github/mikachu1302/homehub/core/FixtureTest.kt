package io.github.mikachu1302.homehub.core

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.File
import java.net.InetAddress

/** Runs every case in spec/fixtures (made-up data) against the core parsers. */
class FixtureTest {

    private fun cases(file: String): List<JSONObject> {
        val dir = System.getProperty("fixtures") ?: error("fixtures system property not set")
        val arr = JSONObject(File(dir, file).readText()).getJSONArray("cases")
        assertTrue("$file has no cases", arr.length() > 0)
        return (0 until arr.length()).map { arr.getJSONObject(it) }
    }

    /** A string input is the raw response text; anything else is a JSON document. */
    private fun raw(case: JSONObject): String = when (val v = case.get("input")) {
        is String -> v
        else -> v.toString()
    }

    @Test
    fun identity() = cases("shelly-identity.json").forEach { c ->
        val name = c.getString("name")
        val got = ShellyJson.parseIdentity(raw(c))
        if (c.isNull("expected")) {
            assertNull(name, got)
        } else {
            val e = c.getJSONObject("expected")
            assertEquals(name, ShellyInfo(e.getString("id"), e.getString("model"), e.getInt("gen"), e.getString("app"), e.getBoolean("auth")), got)
        }
    }

    @Test
    fun rpcEnvelope() = cases("shelly-rpc.json").forEach { c ->
        val name = c.getString("name")
        val e = c.getJSONObject("expected")
        if (e.has("result")) {
            assertEquals(name, e.getJSONObject("result").toString(), ShellyJson.result(raw(c)).toString())
        } else {
            try {
                ShellyJson.result(raw(c))
                fail("$name: expected an error")
            } catch (ex: ShellyException) {
                assertEquals(name, e.getString("error"), ex.message)
            }
        }
    }

    @Test
    fun switchStatus() = cases("shelly-switch-status.json").forEach { c ->
        val e = c.getJSONArray("expected")
        val want = (0 until e.length()).map { i ->
            val o = e.getJSONObject(i)
            SwitchStatus(
                o.getInt("channel"),
                o.getBoolean("on"),
                if (o.isNull("watts")) null else o.getDouble("watts"),
                if (o.isNull("voltage")) null else o.getDouble("voltage"),
            )
        }
        assertEquals(c.getString("name"), want, ShellyJson.parseSwitches(JSONObject(raw(c))))
    }

    @Test
    fun switchConfig() = cases("shelly-switch-config.json").forEach { c ->
        val e = c.getJSONObject("expected")
        val want = SwitchConfig(
            e.getInt("channel"), e.getBoolean("autoOff"), e.getDouble("autoOffDelay"),
            e.getBoolean("autoOn"), e.getDouble("autoOnDelay"),
        )
        assertEquals(c.getString("name"), want, ShellyJson.parseSwitchConfig(JSONObject(raw(c))))
    }

    @Test
    fun delayFormat() = cases("delay-format.json").forEach { c ->
        assertEquals(c.getString("name"), c.getString("expected"), formatDelay(c.getDouble("input")))
    }

    @Test
    fun wattsFormat() = cases("watts-format.json").forEach { c ->
        assertEquals(c.getString("name"), c.getString("expected"), formatWatts(c.getDouble("input")))
    }

    @Test
    fun lanAddress() = cases("lan-address.json").forEach { c ->
        val address = InetAddress.getByName(c.getString("input")) // literals only: no DNS lookup
        assertEquals(c.getString("name"), c.getBoolean("expected"), isLanAddress(address.address))
    }

    @Test
    fun roomGrouping() = cases("room-grouping.json").forEach { c ->
        val input = c.getJSONObject("input")
        val outs = input.getJSONArray("outputs")
        val items = (0 until outs.length()).map { outs.getJSONObject(it).let { o -> o.getString("name") to o.getString("room") } }
        val roomOrder = input.optJSONArray("roomOrder")?.let { a -> (0 until a.length()).map { a.getString(it) } } ?: emptyList()
        val e = c.getJSONArray("expected")
        val want = (0 until e.length()).map { i ->
            val g = e.getJSONObject(i)
            val names = g.getJSONArray("items")
            (if (g.isNull("room")) null else g.getString("room")) to (0 until names.length()).map { names.getString(it) }
        }
        val got = groupByRoom(items, { it.second }, roomOrder).map { g -> g.room to g.items.map { it.first } }
        assertEquals(c.getString("name"), want, got)
    }

    /** The expected pages, built without the parser under test. */
    private fun pagesOf(a: JSONArray): List<CustomPage> = (0 until a.length()).map { i ->
        val p = a.getJSONObject(i)
        val sections = p.getJSONArray("sections")
        CustomPage(
            p.getString("id"), p.getString("title"),
            (0 until sections.length()).map { j ->
                val blocks = sections.getJSONObject(j).getJSONArray("blocks")
                PageSection(
                    (0 until blocks.length()).map { k ->
                        val b = blocks.getJSONObject(k)
                        val kind = BlockKind.entries.single { it.id == b.getString("kind") }
                        if (kind == BlockKind.ACTION) Block(kind, action = actionOf(b)) else Block(kind, b.optString("output"))
                    },
                )
            },
        )
    }

    private fun actionOf(b: JSONObject): Action {
        val steps = b.getJSONArray("steps")
        return Action(
            b.getString("id"), b.getString("name"),
            (0 until steps.length()).map { i ->
                val s = steps.getJSONObject(i)
                Step(StepKind.entries.single { it.id == s.getString("do") }, s.optString("key"), s.optString("output"), s.optInt("seconds"), s.optString("name"))
            },
        )
    }

    @Test
    fun customPages() = cases("custom-pages.json").forEach { c ->
        assertEquals(c.getString("name"), pagesOf(c.getJSONArray("expected")), PagesJson.decode(raw(c)))
    }

    @Test
    fun menuOrder() = cases("menu-order.json").forEach { c ->
        val input = c.getJSONObject("input")
        fun list(a: JSONArray) = (0 until a.length()).map { a.getString(it) }
        val pages = list(input.getJSONArray("pages")).map { CustomPage(it, "Page") }
        assertEquals(c.getString("name"), list(c.getJSONArray("expected")), menuIds(list(input.getJSONArray("order")), pages))
    }

    @Test
    fun actionRun() = cases("action-run.json").forEach { c ->
        val name = c.getString("name")
        val input = c.getJSONObject("input")
        // The action through the stored format, as custom-pages.json reads it.
        val page = "[{\"id\":\"p\",\"sections\":[{\"blocks\":[" +
            input.getJSONObject("action").put("kind", "action").put("id", "a").toString() + "]}]}]"
        val action = PagesJson.decode(page).single().blocks.single().action!!
        val outputs = input.getJSONObject("outputs")
        val results = input.getJSONArray("results")
        val progress = mutableListOf<String>()
        val pauses = mutableListOf<Long>()
        val result = kotlinx.coroutines.runBlocking {
            runSteps(
                action, { k -> if (outputs.has(k)) outputs.getString(k) else null },
                // The step that runs is the one whose progress line came last (steps may repeat, so not by value).
                run = { progress.lastIndex.let { if (results.isNull(it)) null else results.getString(it) } },
                pause = { pauses += it },
                progress = { progress += it },
            )
        }
        val e = c.getJSONObject("expected")
        fun <T> list(a: JSONArray, f: (Int) -> T) = (0 until a.length()).map(f)
        assertEquals(name, list(e.getJSONArray("progress")) { e.getJSONArray("progress").getString(it) }, progress)
        assertEquals(name, list(e.getJSONArray("pauses")) { e.getJSONArray("pauses").getLong(it) }, pauses)
        assertEquals(name, ActionResult(e.getString("text"), e.getBoolean("failed")), result)
    }

    @Test
    fun irKeys() {
        val dir = System.getProperty("fixtures") ?: error("fixtures system property not set")
        val all = JSONObject(File(dir, "ir-keys.json").readText())
        fun keys(name: String) = all.getJSONArray(name).let { a -> (0 until a.length()).map { a.getJSONObject(it).let { k -> IrKey(k.getString("label"), k.getString("bridgeName")) } } }
        assertEquals(keys("amp"), listOf(AmpKeys.power, AmpKeys.mute, AmpKeys.volumeUp, AmpKeys.volumeDown, AmpKeys.inputNext, AmpKeys.inputPrevious))
        assertEquals(
            keys("tv"),
            TvIrKeys.run { listOf(power, mute, source, up, down, left, right, ok, back, volumeUp, volumeDown) },
        )
        assertEquals(keys("hdmi"), HdmiKeys.inputs + HdmiKeys.next)
        // The bridge addresses buttons by name: every key must be a button in the firmware.
        val firmware = Regex("""^\s*name:\s*"([^"]+)"""", RegexOption.MULTILINE).findAll(File(dir, "../../esphome/atom-lite-ir.yaml").readText()).map { it.groupValues[1] }.toSet()
        (keys("amp") + keys("tv") + keys("hdmi")).forEach { assertTrue("${it.bridgeName} is not in the firmware", it.bridgeName in firmware) }
        val action = all.getJSONArray("actionKeys")
        assertEquals(
            (0 until action.length()).map { action.getJSONObject(it).let { k -> k.getString("bridgeName") to k.getString("title") } },
            ACTION_IR_KEYS.map { it.first.bridgeName to it.second },
        )
        val paths = all.getJSONArray("paths")
        for (i in 0 until paths.length()) {
            val p = paths.getJSONObject(i)
            val key = IrKey("x", p.getString("bridgeName"))
            assertEquals(p.getString("press"), irPressPath(key))
            assertEquals(p.getString("state"), irButtonPath(key))
        }
    }

    @Test
    fun fixturesAreValidJson() {
        val dir = File(System.getProperty("fixtures")!!)
        dir.listFiles { f -> f.extension == "json" }!!.forEach { JSONObject(it.readText()) }
        JSONArray("[]")
    }

    @Test
    fun digestChallenges() {
        val dir = System.getProperty("fixtures") ?: error("fixtures system property not set")
        val all = JSONObject(File(dir, "digest-auth.json").readText())
        val challenges = all.getJSONArray("challenges")
        for (i in 0 until challenges.length()) {
            val c = challenges.getJSONObject(i)
            val name = c.getString("name")
            val got = Digest.parseChallenge(c.getString("input"))
            if (c.isNull("expected")) {
                assertNull(name, got)
            } else {
                val e = c.getJSONObject("expected")
                val want = DigestChallenge(
                    e.getString("realm"),
                    e.getString("nonce"),
                    if (e.isNull("qop")) null else e.getString("qop"),
                    if (e.isNull("opaque")) null else e.getString("opaque"),
                    e.getString("algorithm"),
                )
                assertEquals(name, want, got)
            }
        }
        val responses = all.getJSONArray("responses")
        for (i in 0 until responses.length()) {
            val c = responses.getJSONObject(i)
            fun opt(k: String) = if (c.isNull(k)) null else c.getString(k)
            val ch = DigestChallenge(c.getString("realm"), c.getString("nonce"), opt("qop"), null, c.getString("algorithm"))
            val got = Digest.response(ch, c.getString("user"), c.getString("password"), c.getString("method"), c.getString("uri"), opt("nc"), opt("cnonce"))
            assertEquals(c.getString("name"), c.getString("expected"), got)
        }
    }
}
