package io.github.mikachu1302.homehub.net

import io.github.mikachu1302.homehub.core.VidaaIdentity
import io.github.mikachu1302.homehub.core.VidaaLogin
import io.github.mikachu1302.homehub.core.VidaaTopics
import io.github.mikachu1302.homehub.core.VidaaTvState
import io.github.mikachu1302.homehub.core.VidaaException
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.IOException
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.CountDownLatch
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

/**
 * The MQTT session against a fake TV on 127.0.0.1 (plain TCP: the app adds TLS around the same session). The fake
 * reads and writes MQTT with its own code, not the app's, and answers like the real TV did on 2026-12-12: the last
 * state right after the subscriptions, a broadcast after a key. Login and payloads are made up.
 */
class VidaaSessionTest {
    private val server = ServerSocket(0, 1, InetAddress.getLoopbackAddress())
    private val login = VidaaLogin("02:00:00:AA:BB:01\$his\$20738C_vidaacommon_001", "his\$1", "made-up-password")
    private val topics = VidaaTopics(login.clientId)

    /** What the fake TV received: "connect <client> <user> <password>", "subscribe <topic>", "publish <topic> <payload>", "ping", "disconnect". */
    private val received = LinkedBlockingQueue<String>()
    private var tv: Socket? = null

    @After
    fun stop() {
        tv?.close()
        server.close()
    }

    private fun packet(header: Int, body: ByteArray): ByteArray {
        require(body.size < 128)
        return byteArrayOf(header.toByte(), body.size.toByte()) + body
    }

    private fun message(topic: String, payload: String) =
        packet(0x30, byteArrayOf(0, topic.length.toByte()) + topic.toByteArray() + payload.toByteArray())

    /** Accepts one client; answers CONNECT with [code], then runs [script] once all seven subscriptions are in. */
    private fun fakeTv(code: Int = 0, script: (Socket) -> Unit = {}) = Thread {
        runCatching {
            val socket = server.accept().also { tv = it }
            val input = DataInputStream(socket.getInputStream())
            fun text(): String = ByteArray(input.readUnsignedShort()).also { input.readFully(it) }.toString(Charsets.UTF_8)
            var subscriptions = 0
            while (true) {
                val header = input.readUnsignedByte()
                var length = 0
                var shift = 0
                while (true) {
                    val b = input.readUnsignedByte()
                    length = length or ((b and 0x7F) shl shift)
                    shift += 7
                    if (b and 0x80 == 0) break
                }
                val body = DataInputStream(ByteArray(length).also { input.readFully(it) }.inputStream())
                when (header shr 4) {
                    1 -> {
                        body.skipBytes(10) // "MQTT", level, flags, keep-alive
                        val client = ByteArray(body.readUnsignedShort()).also { body.readFully(it) }.toString(Charsets.UTF_8)
                        val user = ByteArray(body.readUnsignedShort()).also { body.readFully(it) }.toString(Charsets.UTF_8)
                        val password = ByteArray(body.readUnsignedShort()).also { body.readFully(it) }.toString(Charsets.UTF_8)
                        received += "connect $client $user $password"
                        socket.getOutputStream().write(byteArrayOf(0x20, 2, 0, code.toByte()))
                        if (code != 0) return@runCatching socket.close()
                    }
                    8 -> {
                        val id = body.readUnsignedShort()
                        received += "subscribe " + ByteArray(body.readUnsignedShort()).also { body.readFully(it) }.toString(Charsets.UTF_8)
                        socket.getOutputStream().write(byteArrayOf(0x90.toByte(), 3, (id shr 8).toByte(), id.toByte(), 0))
                        if (++subscriptions == 7) script(socket)
                    }
                    3 -> {
                        val topic = ByteArray(body.readUnsignedShort()).also { body.readFully(it) }.toString(Charsets.UTF_8)
                        received += "publish $topic " + body.readBytes().toString(Charsets.UTF_8)
                    }
                    12 -> {
                        received += "ping"
                        socket.getOutputStream().write(byteArrayOf(0xD0.toByte(), 0))
                    }
                    14 -> received += "disconnect"
                }
            }
        }
    }.apply { isDaemon = true; start() }

    private fun next(): String = received.poll(5, TimeUnit.SECONDS) ?: error("the fake TV got nothing")

    private fun client() = Socket(InetAddress.getLoopbackAddress(), server.localPort)

    @Test
    fun logsInSubscribesAndHearsTheTv() {
        fakeTv { socket ->
            // Two packets in one write, the second cut in half: the reader must put them together.
            val state = message(VidaaTopics.STATE, """{"statetype":"sourceswitch","sourceid":"HDMI1","displayname":"Console"}""")
            val volume = message(VidaaTopics.VOLUME_CHANGE, """{"volume_type":0,"volume_value":46}""")
            val all = ByteArrayOutputStream().apply { write(state); write(volume) }.toByteArray()
            socket.getOutputStream().write(all, 0, all.size - 5)
            socket.getOutputStream().flush()
            Thread.sleep(50)
            socket.getOutputStream().write(all, all.size - 5, 5)
        }
        var state = VidaaTvState()
        val heard = CountDownLatch(2)
        val closed = CountDownLatch(1)
        val session = VidaaSession(client(), login, { topic, payload ->
            state = state.apply(topic, payload)
            heard.countDown()
        }, closed::countDown)

        assertEquals("connect ${login.clientId} ${login.username} ${login.password}", next())
        assertEquals(topics.subscriptions.map { "subscribe $it" }, List(7) { next() })
        assertTrue(heard.await(5, TimeUnit.SECONDS))
        assertEquals(VidaaTvState(on = true, sourceId = "HDMI1", showing = "Console", volume = 46), state)

        session.publish(session.topics.sendKey, "KEY_OK")
        session.publish(session.topics.changeSource, VidaaTopics.sourcePayload("HDMI2"))
        assertEquals("publish ${topics.sendKey} KEY_OK", next())
        assertEquals("publish ${topics.changeSource} {\"sourceid\":\"HDMI2\"}", next())

        session.close()
        assertEquals("disconnect", next())
        assertTrue(closed.await(5, TimeUnit.SECONDS))
        try {
            session.publish(session.topics.sendKey, "KEY_OK")
            fail("a closed session must not send")
        } catch (_: IOException) {
        }
    }

    @Test
    fun aRefusedLoginSaysSo() {
        fakeTv(code = 5)
        try {
            VidaaSession(client(), login, { _, _ -> }, {})
            fail("expected a refusal")
        } catch (e: VidaaRefusedException) {
            assertEquals(5, e.code)
        }
    }

    @Test
    fun theTvGoingAwayEndsTheSession() {
        fakeTv { it.close() }
        val closed = CountDownLatch(1)
        VidaaSession(client(), login, { _, _ -> }, closed::countDown)
        assertTrue(closed.await(5, TimeUnit.SECONDS))
    }

    @Test
    fun aTvThatHangsUpBeforeAnsweringIsAnError() {
        Thread { runCatching { server.accept().close() } }.apply { isDaemon = true; start() }
        try {
            VidaaSession(client(), login, { _, _ -> }, {})
            fail("expected an error")
        } catch (_: IOException) {
        }
    }

    @Test
    fun aBrokenImportSaysSo() {
        // A made-up identity that is no certificate at all: the import says so instead of failing later.
        try {
            VidaaTls(VidaaIdentity(byteArrayOf(0x30, 3, 2, 1, 7), byteArrayOf(0x30, 0)))
            fail("expected an error")
        } catch (e: VidaaException) {
            assertEquals("The certificate in the file cannot be read.", e.message)
        }
    }
}
