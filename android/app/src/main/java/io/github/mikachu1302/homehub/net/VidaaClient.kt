package io.github.mikachu1302.homehub.net

import android.annotation.SuppressLint
import io.github.mikachu1302.homehub.core.Mqtt
import io.github.mikachu1302.homehub.core.MqttException
import io.github.mikachu1302.homehub.core.MqttPacket
import io.github.mikachu1302.homehub.core.MqttReader
import io.github.mikachu1302.homehub.core.VIDAA_PORT
import io.github.mikachu1302.homehub.core.VidaaException
import io.github.mikachu1302.homehub.core.VidaaIdentity
import io.github.mikachu1302.homehub.core.VidaaLogin
import io.github.mikachu1302.homehub.core.VidaaTopics
import java.io.Closeable
import java.io.IOException
import java.net.InetSocketAddress
import java.net.Socket
import java.security.KeyFactory
import java.security.MessageDigest
import java.security.Principal
import java.security.PrivateKey
import java.security.cert.CertificateException
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.security.interfaces.RSAPrivateKey
import java.security.interfaces.RSAPublicKey
import java.security.spec.PKCS8EncodedKeySpec
import java.util.concurrent.atomic.AtomicBoolean
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSocket
import javax.net.ssl.X509KeyManager
import javax.net.ssl.X509TrustManager

/** The TV answered CONNECT with a refusal: a wrong login, or a token it no longer knows. */
class VidaaRefusedException(val code: Int) : IOException("the TV refused the login (code $code)")

/** Another certificate than the one the TV had when it was paired. */
class VidaaPinException : CertificateException("TV certificate changed - pair again")

/**
 * TLS to the Hisense TV's remote port with the imported client certificate ([VidaaIdentity]; docs/PROTOCOLS.md).
 * Building it checks the import: a certificate and an RSA key that belong together.
 */
class VidaaTls(identity: VidaaIdentity) {
    val certificate: X509Certificate
    private val key: PrivateKey

    init {
        certificate = try {
            CertificateFactory.getInstance("X.509").generateCertificate(identity.certificate.inputStream()) as X509Certificate
        } catch (_: Exception) {
            throw VidaaException("The certificate in the file cannot be read.")
        }
        key = try {
            KeyFactory.getInstance("RSA").generatePrivate(PKCS8EncodedKeySpec(identity.key))
        } catch (_: Exception) {
            throw VidaaException("The private key in the file cannot be read (an RSA key is needed).")
        }
        if ((certificate.publicKey as? RSAPublicKey)?.modulus != (key as? RSAPrivateKey)?.modulus) {
            throw VidaaException("The private key does not belong to the certificate.")
        }
    }

    /** Always offers the imported certificate, whatever issuers the TV lists. */
    private val keyManager = object : X509KeyManager {
        override fun getClientAliases(keyType: String?, issuers: Array<out Principal>?) = arrayOf(ALIAS)
        override fun chooseClientAlias(keyType: Array<out String>?, issuers: Array<out Principal>?, socket: Socket?) = ALIAS
        override fun getServerAliases(keyType: String?, issuers: Array<out Principal>?): Array<String>? = null
        override fun chooseServerAlias(keyType: String?, issuers: Array<out Principal>?, socket: Socket?): String? = null
        override fun getCertificateChain(alias: String?) = arrayOf(certificate)
        override fun getPrivateKey(alias: String?): PrivateKey = key
    }

    /**
     * Opens the connection. The TV's own certificate is self-signed, so there is no CA to check: [pin] null accepts
     * any (pairing, which records it), otherwise only the certificate with that SHA-256 (hex) is accepted. The host
     * is resolved first and must be on the LAN (AGENTS.md).
     */
    fun open(host: String, pin: String?, port: Int = VIDAA_PORT, timeoutMs: Int = 5000): SSLSocket {
        // The protocol needs it: the check is the pin, not a CA; trust-all only while pairing, which records the pin.
        @SuppressLint("CustomX509TrustManager")
        val trust = object : X509TrustManager {
            override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?) = Unit
            override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?) {
                val cert = chain?.firstOrNull() ?: throw CertificateException("no certificate")
                if (pin != null && fingerprint(cert) != pin) throw VidaaPinException()
            }
            override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
        }
        val context = SSLContext.getInstance("TLS").apply { init(arrayOf(keyManager), arrayOf(trust), null) }
        val socket = context.socketFactory.createSocket() as SSLSocket
        try {
            socket.connect(InetSocketAddress(LanHttp.resolveLan(host), port), timeoutMs)
            socket.soTimeout = timeoutMs
            socket.startHandshake()
        } catch (e: Exception) {
            socket.close()
            throw e
        }
        return socket
    }

    companion object {
        private const val ALIAS = "vidaa"

        fun fingerprint(cert: X509Certificate): String =
            MessageDigest.getInstance("SHA-256").digest(cert.encoded).joinToString("") { "%02x".format(it) }
    }
}

/**
 * One MQTT session with the TV over an open [socket] (TLS in the app, a plain loopback socket in the tests). The
 * constructor logs in and subscribes, or throws ([VidaaRefusedException] when the TV refuses the login). Then
 * [onMessage] gets every message from the TV on a reader thread, and [onClosed] is called once when the session ends,
 * whoever ended it. A ping every 25 s keeps it open; a TV that is silent for 75 s counts as gone.
 */
class VidaaSession(
    private val socket: Socket,
    login: VidaaLogin,
    private val onMessage: (topic: String, payload: String) -> Unit,
    private val onClosed: () -> Unit,
) : Closeable {
    val topics = VidaaTopics(login.clientId)
    private val out = socket.getOutputStream()
    private val closed = AtomicBoolean(false)

    init {
        try {
            val reader = MqttReader()
            val input = socket.getInputStream()
            val buffer = ByteArray(4096)
            socket.soTimeout = CONNECT_TIMEOUT_MS
            write(Mqtt.connect(login.clientId, login.username, login.password, KEEP_ALIVE_S))
            var early: List<MqttPacket> = emptyList()
            while (early.isEmpty()) {
                val n = input.read(buffer)
                if (n < 0) throw IOException("the TV closed the connection")
                early = reader.feed(buffer.copyOf(n))
            }
            val ack = early.first() as? MqttPacket.ConnAck ?: throw IOException("unexpected answer from the TV")
            if (ack.code != 0) throw VidaaRefusedException(ack.code)
            topics.subscriptions.forEachIndexed { i, topic -> write(Mqtt.subscribe(i + 1, topic)) }
            socket.soTimeout = SILENCE_TIMEOUT_MS
            Thread({ read(reader, early.drop(1)) }, "vidaa-reader").apply { isDaemon = true }.start()
            Thread(::ping, "vidaa-ping").apply { isDaemon = true }.start()
        } catch (e: Exception) {
            runCatching { socket.close() }
            throw if (e is MqttException) IOException(e.message) else e
        }
    }

    /** Sends [payload] to [topic]; throws [IOException] when the session is gone. */
    fun publish(topic: String, payload: String) = write(Mqtt.publish(topic, payload))

    private fun write(bytes: ByteArray) = synchronized(out) {
        out.write(bytes)
        out.flush()
    }

    private fun read(reader: MqttReader, early: List<MqttPacket>) {
        try {
            early.forEach(::deliver)
            val input = socket.getInputStream()
            val buffer = ByteArray(4096)
            while (true) {
                val n = input.read(buffer)
                if (n < 0) break
                reader.feed(buffer.copyOf(n)).forEach(::deliver)
            }
        } catch (_: Exception) {
            // Closed, timed out or a malformed stream: the session is over either way.
        } finally {
            end()
        }
    }

    private fun deliver(packet: MqttPacket) {
        if (packet is MqttPacket.Publish) onMessage(packet.topic, packet.payload)
    }

    private fun ping() {
        try {
            while (!closed.get()) {
                Thread.sleep(PING_EVERY_MS)
                if (!closed.get()) write(Mqtt.PINGREQ)
            }
        } catch (_: Exception) {
            end()
        }
    }

    private fun end() {
        if (closed.getAndSet(true)) return
        runCatching { socket.close() }
        onClosed()
    }

    override fun close() {
        if (closed.get()) return
        runCatching { write(Mqtt.DISCONNECT) }
        end()
    }

    private companion object {
        const val KEEP_ALIVE_S = 60
        const val PING_EVERY_MS = 25_000L
        const val CONNECT_TIMEOUT_MS = 8_000
        const val SILENCE_TIMEOUT_MS = 75_000
    }
}
