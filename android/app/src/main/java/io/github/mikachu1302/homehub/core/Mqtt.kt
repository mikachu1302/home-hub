package io.github.mikachu1302.homehub.core

import java.io.ByteArrayOutputStream

class MqttException(message: String) : Exception(message)

/** A packet from the broker; only what the Hisense TV's remote protocol needs (docs/PROTOCOLS.md). */
sealed interface MqttPacket {
    /** The answer to CONNECT; [code] 0 = accepted, 4 = bad user name or password, 5 = not authorised. */
    data class ConnAck(val code: Int) : MqttPacket
    data class Publish(val topic: String, val payload: String) : MqttPacket
    data object SubAck : MqttPacket
    data object PingResp : MqttPacket
    /** Any other packet type; ignored. */
    data class Other(val type: Int) : MqttPacket
}

/**
 * The few MQTT 3.1.1 packets the TV's remote protocol uses, written by hand (no library: connect, subscribe and
 * publish at QoS 0 and the keep-alive ping are all there is). Cases: spec/fixtures/vidaa.json, "mqtt".
 */
object Mqtt {
    val PINGREQ = byteArrayOf(0xC0.toByte(), 0)
    val DISCONNECT = byteArrayOf(0xE0.toByte(), 0)

    /** A larger packet than this is not something the TV sends: the connection is dropped instead of buffering it. */
    const val MAX_PACKET = 1 shl 20

    /** CONNECT with a clean session, user name and password. */
    fun connect(clientId: String, username: String, password: String, keepAliveSeconds: Int): ByteArray {
        val body = ByteArrayOutputStream()
        body.write(text("MQTT"))
        body.write(4) // protocol level 3.1.1
        body.write(0xC2) // user name, password, clean session
        body.write(keepAliveSeconds shr 8 and 0xFF)
        body.write(keepAliveSeconds and 0xFF)
        body.write(text(clientId))
        body.write(text(username))
        body.write(text(password))
        return packet(0x10, body.toByteArray())
    }

    /** SUBSCRIBE to one [topic] at QoS 0; [packetId] 1..65535. */
    fun subscribe(packetId: Int, topic: String): ByteArray =
        packet(0x82, byteArrayOf((packetId shr 8 and 0xFF).toByte(), (packetId and 0xFF).toByte()) + text(topic) + 0)

    /** PUBLISH at QoS 0, not retained. */
    fun publish(topic: String, payload: String): ByteArray = packet(0x30, text(topic) + payload.toByteArray())

    private fun text(s: String): ByteArray {
        val bytes = s.toByteArray()
        if (bytes.size > 0xFFFF) throw MqttException("text too long")
        return byteArrayOf((bytes.size shr 8).toByte(), (bytes.size and 0xFF).toByte()) + bytes
    }

    private fun packet(header: Int, body: ByteArray): ByteArray {
        val out = ByteArrayOutputStream()
        out.write(header)
        var n = body.size
        do {
            val digit = n and 0x7F
            n = n shr 7
            out.write(if (n > 0) digit or 0x80 else digit)
        } while (n > 0)
        out.write(body)
        return out.toByteArray()
    }
}

/** Cuts the byte stream from the broker into packets; bytes arrive in any chunks. */
class MqttReader {
    private var buffer = ByteArray(0)

    /** Adds [bytes] and returns every packet that is now complete. Throws [MqttException] on a malformed stream. */
    fun feed(bytes: ByteArray): List<MqttPacket> {
        buffer += bytes
        val packets = mutableListOf<MqttPacket>()
        while (true) {
            if (buffer.size < 2) break
            var length = 0
            var used = 1
            var complete = false
            while (used < buffer.size) {
                val b = buffer[used].toInt() and 0xFF
                length = length or ((b and 0x7F) shl (7 * (used - 1)))
                used++
                if (b and 0x80 == 0) {
                    complete = true
                    break
                }
                if (used > 4) throw MqttException("malformed packet length")
            }
            if (!complete) break
            if (length > Mqtt.MAX_PACKET) throw MqttException("packet too large")
            if (buffer.size < used + length) break
            packets += parse(buffer[0].toInt() and 0xFF, buffer.copyOfRange(used, used + length))
            buffer = buffer.copyOfRange(used + length, buffer.size)
        }
        return packets
    }

    private fun parse(header: Int, body: ByteArray): MqttPacket = when (header shr 4) {
        2 -> if (body.size >= 2) MqttPacket.ConnAck(body[1].toInt() and 0xFF) else throw MqttException("malformed CONNACK")
        3 -> {
            if (body.size < 2) throw MqttException("malformed PUBLISH")
            val topicLength = ((body[0].toInt() and 0xFF) shl 8) or (body[1].toInt() and 0xFF)
            // QoS 1 and 2 carry a packet id after the topic (not expected: every subscription asks for QoS 0).
            val start = 2 + topicLength + if (header shr 1 and 3 > 0) 2 else 0
            if (start > body.size) throw MqttException("malformed PUBLISH")
            MqttPacket.Publish(String(body, 2, topicLength), String(body, start, body.size - start))
        }
        9 -> MqttPacket.SubAck
        13 -> MqttPacket.PingResp
        else -> MqttPacket.Other(header shr 4)
    }
}
