package io.github.mikachu1302.homehub.tv

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

// All names, addresses and ids below are made up.
class TvAudioTest {
    private val description = """
        <?xml version="1.0"?><root xmlns="urn:schemas-upnp-org:device-1-0"><device>
        <friendlyName>Test &amp; Lounge</friendlyName>
        <serviceList>
          <service><serviceType>urn:schemas-upnp-org:service:ConnectionManager:1</serviceType><controlURL>/ctl/cm</controlURL></service>
          <service><serviceType>urn:schemas-upnp-org:service:RenderingControl:1</serviceType><controlURL>/ctl/rc</controlURL></service>
        </serviceList></device></root>
    """.trimIndent()

    @Test
    fun descriptionGivesNameAndRenderingControlPath() {
        assertEquals("Test & Lounge" to "/ctl/rc", Upnp.parseDescription(description))
        assertNull(Upnp.parseDescription("<root><device><friendlyName>Lamp</friendlyName></device></root>"))
    }

    @Test
    fun ssdpAnswerGivesLocation() {
        val answer = "HTTP/1.1 200 OK\r\nCACHE-CONTROL: max-age=1800\r\nLocation: http://192.0.2.7:38400/desc.xml\r\nST: x\r\n\r\n"
        assertEquals("http://192.0.2.7:38400/desc.xml", Upnp.location(answer))
        assertNull(Upnp.location("HTTP/1.1 200 OK\r\n\r\n"))
    }

    @Test
    fun envelopeNamesActionAndInstance() {
        val body = Upnp.envelope("SetVolume", "<Channel>Master</Channel><DesiredVolume>30</DesiredVolume>")
        assertTrue("<u:SetVolume xmlns:u=\"${Upnp.RENDERING}\">" in body)
        assertTrue("<InstanceID>0</InstanceID><Channel>Master</Channel><DesiredVolume>30</DesiredVolume>" in body)
        assertEquals("30", Upnp.tag(body, "DesiredVolume"))
    }

    private fun http(text: String) = readHttp(text.toByteArray().inputStream())

    @Test
    fun readsContentLengthChunkedAndCloseDelimitedAnswers() {
        assertEquals(HttpAnswer(200, "hello"), http("HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nhello"))
        assertEquals(HttpAnswer(200, "hello world"), http("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n6\r\n world\r\n0\r\n\r\n"))
        assertEquals(HttpAnswer(500, "oops"), http("HTTP/1.1 500 Error\r\nConnection: close\r\n\r\noops"))
    }

    @Test
    fun dialRequestsAreAPlainPostToTheApplication() {
        // The request is built inside startDialApp; check the shape by running it against a one-shot local server.
        val server = java.net.ServerSocket(0)
        val seen = java.util.concurrent.atomic.AtomicReference("")
        val thread = Thread {
            server.accept().use { socket ->
                val buffer = ByteArray(2048)
                seen.set(String(buffer, 0, socket.getInputStream().read(buffer)))
                socket.getOutputStream().write("HTTP/1.1 201 Created\r\nContent-Length: 0\r\n\r\n".toByteArray())
            }
        }.also { it.start() }
        startDialApp("127.0.0.1", "Netflix", server.localPort)
        thread.join(2000)
        server.close()
        assertTrue(seen.get().startsWith("POST /apps/Netflix HTTP/1.1\r\n"))
        assertTrue("Content-Length: 0" in seen.get())
    }

    @Test
    fun macAddressesParseInCommonSpellings() {
        val expected = byteArrayOf(0x02, 0x1A, 0x2B, 0x3C, 0x4D, 0x5E)
        assertArrayEquals(expected, Wol.parseMac("02:1a:2b:3c:4d:5e"))
        assertArrayEquals(expected, Wol.parseMac("02-1A-2B-3C-4D-5E"))
        assertArrayEquals(expected, Wol.parseMac("021a2b3c4d5e"))
        assertNull(Wol.parseMac("02:1a:2b:3c:4d"))
        assertNull(Wol.parseMac("02:1a:2b:3c:4d:5g"))
        assertNull(Wol.parseMac(""))
    }

    @Test
    fun broadcastAddressFollowsThePrefix() {
        assertEquals("192.0.2.255", Wol.broadcastOf(byteArrayOf(192.toByte(), 0, 2, 7), 24))
        assertEquals("198.51.255.255", Wol.broadcastOf(byteArrayOf(198.toByte(), 51, 100, 9), 16))
        assertEquals("192.0.2.127", Wol.broadcastOf(byteArrayOf(192.toByte(), 0, 2, 7), 25))
        assertEquals("192.0.2.7", Wol.broadcastOf(byteArrayOf(192.toByte(), 0, 2, 7), 32))
    }

    @Test
    fun magicPacketIsSixFFsAndSixteenCopies() {
        val mac = byteArrayOf(1, 2, 3, 4, 5, 6)
        val packet = Wol.packet(mac)
        assertEquals(102, packet.size)
        assertTrue(packet.take(6).all { it == 0xFF.toByte() })
        repeat(16) { assertArrayEquals(mac, packet.copyOfRange(6 + it * 6, 12 + it * 6)) }
    }

    @Test
    fun `the volume keys have one target, stored as two settings`() {
        assertEquals(VolumeTarget.TV, RemoteSettings().volumeTarget)
        assertEquals(VolumeTarget.STICK, RemoteSettings(tvVolume = false).volumeTarget)
        // The amplifier wins while it is chosen, and remembers what was chosen before.
        val amp = RemoteSettings(tvVolume = false).with(VolumeTarget.AMPLIFIER)
        assertEquals(VolumeTarget.AMPLIFIER, amp.volumeTarget)
        assertEquals(false, amp.tvVolume)
        assertEquals(RemoteSettings(tvVolume = true, ampVolume = false), amp.with(VolumeTarget.TV))
        assertEquals(RemoteSettings(tvVolume = false, ampVolume = false), RemoteSettings(ampVolume = true).with(VolumeTarget.STICK))
    }

    @Test
    fun savedTvKeepsItsWakeAddress() {
        val tv = AudioTv("Test", "192.0.2.7", 38400, "/ctl/rc", mac = "02:1a:2b:3c:4d:5e")
        assertEquals(tv, parseAudioTv(audioTvToJson(tv)))
        val without = tv.copy(mac = null)
        assertEquals(without, parseAudioTv(audioTvToJson(without)))
        // A TV found by its remote port alone (made-up address): stored like any other, without a renderer.
        val remoteOnly = remoteOnlyTv("192.0.2.8")
        assertEquals(remoteOnly, parseAudioTv(audioTvToJson(remoteOnly)))
        assertEquals(false, remoteOnly.hasRenderer)
        assertEquals(true, tv.hasRenderer)
    }
}
