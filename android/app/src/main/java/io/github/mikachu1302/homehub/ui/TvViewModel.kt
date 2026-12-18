package io.github.mikachu1302.homehub.ui

import android.app.Application
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import io.github.mikachu1302.homehub.core.VIDAA_INFO_PATH
import io.github.mikachu1302.homehub.core.VIDAA_INFO_PORT
import io.github.mikachu1302.homehub.core.VidaaException
import io.github.mikachu1302.homehub.core.VidaaIdentity
import io.github.mikachu1302.homehub.core.VidaaKey
import io.github.mikachu1302.homehub.core.VidaaLogin
import io.github.mikachu1302.homehub.core.VidaaPairing
import io.github.mikachu1302.homehub.core.VidaaSource
import io.github.mikachu1302.homehub.core.TvTargets
import io.github.mikachu1302.homehub.core.VidaaToken
import io.github.mikachu1302.homehub.core.VidaaTokenState
import io.github.mikachu1302.homehub.core.VidaaTopics
import io.github.mikachu1302.homehub.core.VidaaTvState
import io.github.mikachu1302.homehub.core.newVidaaClient
import io.github.mikachu1302.homehub.core.vidaaAuthOrder
import io.github.mikachu1302.homehub.core.vidaaLogin
import io.github.mikachu1302.homehub.core.vidaaMac
import io.github.mikachu1302.homehub.core.vidaaPinAccepted
import io.github.mikachu1302.homehub.core.vidaaProtocol
import io.github.mikachu1302.homehub.core.vidaaToken
import io.github.mikachu1302.homehub.data.SecretStore
import io.github.mikachu1302.homehub.data.Store
import io.github.mikachu1302.homehub.net.LanHttp
import io.github.mikachu1302.homehub.net.NotLanException
import io.github.mikachu1302.homehub.net.VidaaPinException
import io.github.mikachu1302.homehub.net.VidaaRefusedException
import io.github.mikachu1302.homehub.net.VidaaSession
import io.github.mikachu1302.homehub.net.VidaaTls
import io.github.mikachu1302.homehub.tv.TvRemoteKeys
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.updateAndGet
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import java.io.IOException
import java.text.SimpleDateFormat
import java.util.Locale
import javax.net.ssl.SSLException

/** The connection to the Hisense TV, for the status line. */
enum class TvLink {
    Idle, Connecting, Connected, Retrying,
    /** The TV refused the stored token, or it ran out. */
    PairAgain,
    /** Another certificate answers at the TV's address than the one it was paired with. */
    CertificateChanged,
}

sealed interface TvPairingUi {
    data object None : TvPairingUi
    data object Starting : TvPairingUi
    /** The TV shows a 4-digit PIN; [wrong]: the last one was refused or came too late, the TV shows a new one. */
    data class WaitingForPin(val wrong: Boolean = false) : TvPairingUi
    data object Finishing : TvPairingUi
    data class Failed(val message: String) : TvPairingUi
}

/**
 * The TV page's view model: the Hisense TV over its own remote protocol (core/Vidaa.kt, docs/PROTOCOLS.md). Built
 * like tv-remote's `RemoteViewModel` for the stick: connected while a page with the TV's keys is visible, pairing
 * only on the user's action, the TV pinned to the certificate it paired with. The TV's address is the one from
 * Settings > TV; the client certificate is imported there and, like the pairing, kept in [SecretStore].
 */
@OptIn(ExperimentalCoroutinesApi::class)
class TvViewModel(app: Application) : AndroidViewModel(app), TvRemoteKeys, TvTargets {
    /** The Android TV page sends its volume keys here once this is true (tv/RemoteViewModel). */
    override val paired: Boolean get() = _pairing.value != null && _identity.value != null

    override fun volume(up: Boolean): Boolean = press(if (up) VidaaKey.VOLUME_UP else VidaaKey.VOLUME_DOWN)

    override fun mute(): Boolean = press(VidaaKey.MUTE)

    private val store = Store(app)
    private val secrets = SecretStore(app)

    private val _identity = MutableStateFlow(secrets.vidaaIdentity)
    /** One line about the imported certificate (its name and end date); null when none is imported. */
    val certificate: StateFlow<String?> get() = _certificate
    private val _certificate = MutableStateFlow(_identity.value?.let(::describe))

    private val _pairing = MutableStateFlow(secrets.vidaaPairing)
    val pairedFlow: StateFlow<Boolean> get() = _paired
    private val _paired = MutableStateFlow(_pairing.value != null)

    private val _link = MutableStateFlow(TvLink.Idle)
    val link: StateFlow<TvLink> = _link

    private val _state = MutableStateFlow(VidaaTvState())
    /** What the TV last reported; empty while not connected. */
    val state: StateFlow<VidaaTvState> = _state

    private val _sources = MutableStateFlow(emptyList<VidaaSource>())
    /** The inputs the TV last listed, kept while the app runs: the action editor offers them also while not connected. */
    val sources: StateFlow<List<VidaaSource>> = _sources

    private val _pairingUi = MutableStateFlow<TvPairingUi>(TvPairingUi.None)
    val pairingUi: StateFlow<TvPairingUi> = _pairingUi

    @Volatile private var session: VidaaSession? = null
    @Volatile private var visible = false
    private var loop: Job? = null
    private val retryNow = Channel<Unit>(Channel.CONFLATED)

    /** One sender at a time, in order. */
    private val sender = Dispatchers.IO.limitedParallelism(1)

    private fun now() = System.currentTimeMillis() / 1000

    private fun describe(identity: VidaaIdentity): String? = runCatching {
        val cert = VidaaTls(identity).certificate
        val name = Regex("CN=([^,]+)").find(cert.subjectX500Principal.name)?.groupValues?.get(1) ?: "Certificate"
        "$name · valid until " + SimpleDateFormat("yyyy-MM-dd", Locale.US).format(cert.notAfter)
    }.getOrNull()

    // ------------------------------------------------------------ certificate (Settings > TV)

    /** Takes the certificate and key from PEM [text] (the user's file); null when stored, else why not. */
    fun importCertificate(text: String): String? = try {
        val identity = VidaaIdentity.fromPem(text)
        VidaaTls(identity) // checks that both can be read and belong together
        secrets.vidaaIdentity = identity
        _identity.value = identity
        _certificate.value = describe(identity)
        reconnect()
        null
    } catch (e: VidaaException) {
        e.message
    }

    fun removeCertificate() {
        stopConnection()
        secrets.vidaaIdentity = null
        _identity.value = null
        _certificate.value = null
    }

    // ------------------------------------------------------------ connection

    private fun reconnect() {
        if (visible) onForeground()
    }

    /** A page with the TV's keys is on screen: keep a connection, reconnecting when it drops. */
    fun onForeground() {
        visible = true
        if (loop?.isActive == true || _pairing.value == null || _identity.value == null) return
        if (_pairingUi.value != TvPairingUi.None) return // the pairing owns the connection meanwhile
        loop = viewModelScope.launch(Dispatchers.IO) { connectionLoop() }
    }

    /** That page or the app left the screen: close the connection. */
    fun onBackground() {
        visible = false
        stopConnection()
    }

    private suspend fun connectionLoop() {
        var wait = 500L
        var failures = 0
        while (true) {
            val tv = store.volumeTv ?: return
            val identity = _identity.value ?: return
            val pairing = _pairing.value ?: return
            val tokenState = pairing.tokenState(now())
            if (tokenState == VidaaTokenState.EXPIRED) {
                _link.value = TvLink.PairAgain
                return
            }
            _link.value = if (failures == 0) TvLink.Connecting else TvLink.Retrying
            val closed = CompletableDeferred<Unit>()
            try {
                val refresh = tokenState == VidaaTokenState.REFRESH
                val login = VidaaLogin(pairing.clientId, pairing.username, if (refresh) pairing.token.refresh else pairing.token.access)
                val s = VidaaSession(VidaaTls(identity).open(tv.host, pairing.pin), login, ::onMessage) { closed.complete(Unit) }
                session = s
                if (refresh) s.publish(s.topics.getToken, VidaaTopics.tokenPayload(pairing.token.refresh))
                // The TV sends its last state by itself; ask anyway, and for what it does not send unasked.
                s.publish(s.topics.getState, "")
                s.publish(s.topics.sourceList, "")
                s.publish(s.topics.getVolume, "")
                _link.value = TvLink.Connected
                failures = 0
                wait = 500
                closed.await()
            } catch (e: CancellationException) {
                throw e
            } catch (_: VidaaRefusedException) {
                // The token is not the TV's any more (reset, or paired too long ago): only pairing helps.
                _link.value = TvLink.PairAgain
                return
            } catch (e: Exception) {
                if (generateSequence<Throwable>(e) { it.cause }.any { it is VidaaPinException }) {
                    _link.value = TvLink.CertificateChanged
                    return
                }
                failures++
            }
            session = null
            _state.value = VidaaTvState()
            _link.value = TvLink.Retrying
            withTimeoutOrNull(wait) { retryNow.receive() }
            wait = minOf(wait * 2, 8_000)
        }
    }

    /** A message from the TV on the remote's connection: new tokens are stored, everything else is state. */
    private fun onMessage(topic: String, payload: String) {
        vidaaToken(topic, payload, now())?.let { token ->
            _pairing.value?.let { savePairing(it.copy(token = token)) }
            return
        }
        val next = _state.updateAndGet { it.apply(topic, payload) }
        if (next.sources.isNotEmpty()) _sources.value = next.sources
    }

    private fun savePairing(pairing: VidaaPairing?) {
        secrets.vidaaPairing = pairing
        _pairing.value = pairing
        _paired.value = pairing != null
    }

    /** The status was tapped: retry now instead of waiting. */
    fun retry() {
        if (_link.value == TvLink.PairAgain || _link.value == TvLink.CertificateChanged) return
        retryNow.trySend(Unit)
        reconnect()
    }

    private fun stopConnection() {
        loop?.cancel()
        loop = null
        session?.close()
        session = null
        _state.value = VidaaTvState()
        _link.value = TvLink.Idle
    }

    // ------------------------------------------------------------ sending

    private fun send(action: (VidaaSession) -> Unit): Boolean {
        val s = session
        if (s == null) {
            retry() // a press while disconnected wakes the reconnect loop
            return false
        }
        viewModelScope.launch(sender) {
            try {
                action(s)
            } catch (_: IOException) {
                // The session closed itself; the loop reconnects.
            }
        }
        return true
    }

    /** The amplifier's volume keys (the IR Bridge), set by MainActivity; used when Settings > TV says so. */
    @Volatile var amp: io.github.mikachu1302.homehub.tv.AmpVolume? = null
    private var lastAmpPress = 0L

    /** The volume keys belong to the amplifier: the setting is on and the IR Bridge is set up. */
    fun ampTakesVolume(): Boolean = store.remote.ampVolume && amp?.ready == true

    /** Sends one key; false when the TV is not connected (nothing was sent). */
    fun press(key: VidaaKey): Boolean {
        if ((key == VidaaKey.VOLUME_UP || key == VidaaKey.VOLUME_DOWN || key == VidaaKey.MUTE) && ampTakesVolume()) {
            val amp = amp ?: return false
            // A held key repeats quickly; a repeat is dropped while a press is still on its way to the bridge.
            val now = android.os.SystemClock.elapsedRealtime()
            val repeat = now - lastAmpPress < 250
            lastAmpPress = now
            if (key == VidaaKey.MUTE) amp.mute() else amp.volume(up = key == VidaaKey.VOLUME_UP, repeat = repeat)
            return true
        }
        val sent = send { it.publish(it.topics.sendKey, key.code) }
        // The TV broadcasts a new level by itself; the mute state is read back (AGENTS.md: show real state).
        if (sent && key == VidaaKey.MUTE) {
            viewModelScope.launch {
                delay(400)
                send { it.publish(it.topics.getVolume, "") }
            }
        }
        return sent
    }

    /** Switches to the input with the TV's own id [sourceId]; the page shows it once the TV reports the switch. */
    fun selectSource(sourceId: String): Boolean = send { it.publish(it.topics.changeSource, VidaaTopics.sourcePayload(sourceId)) }

    // ------------------------------------------------------------ action steps (core/Actions.kt)

    /** Connected within [ms]? The page with the action is open, so the loop is running or [retry] starts it. */
    private suspend fun awaitConnected(ms: Long): Boolean {
        if (_link.value != TvLink.Connected) {
            retry()
            withTimeoutOrNull(ms) { _link.first { it == TvLink.Connected || it == TvLink.PairAgain || it == TvLink.CertificateChanged } }
        }
        return _link.value == TvLink.Connected
    }

    /** Power only when the TV reports the other state: the key toggles. */
    override suspend fun tvPower(on: Boolean): String? {
        if (!paired) return "TV not paired"
        // A TV in deep standby never answers: "on" gives up quickly so that Wake-on-LAN can go out.
        if (!awaitConnected(if (on) 3_000 else 5_000)) return if (on) "can't reach the TV" else "can't reach the TV (already off?)"
        val now = withTimeoutOrNull(2_000) { _state.first { it.on != null } }?.on ?: return "the TV did not say whether it is on"
        if (now == on) return null
        return if (press(VidaaKey.POWER)) null else "can't reach the TV"
    }

    /** Waits for a TV that is just coming on (about 4 s from standby, longer after Wake-on-LAN). */
    override suspend fun tvInput(sourceId: String): String? {
        if (!paired) return "TV not paired"
        if (!awaitConnected(20_000)) return "can't reach the TV"
        withTimeoutOrNull(10_000) { _state.first { it.on == true } } ?: return "the TV is not on"
        return if (selectSource(sourceId)) null else "can't reach the TV"
    }

    override suspend fun tvKey(code: String): String? {
        if (!paired) return "TV not paired"
        if (!awaitConnected(10_000)) return "can't reach the TV"
        return if (send { it.publish(it.topics.sendKey, code) }) null else "can't reach the TV"
    }

    // ------------------------------------------------------------ pairing

    private var pairJob: Job? = null
    @Volatile private var pairingSession: VidaaSession? = null
    @Volatile private var pairingLogin: VidaaLogin? = null
    @Volatile private var pairingPin: String? = null
    @Volatile private var pinAnswer = CompletableDeferred<Boolean>()
    @Volatile private var tokenAnswer = CompletableDeferred<VidaaToken>()

    private class Stop(message: String) : Exception(message)

    /** The user asked to pair: connect with a fresh login and ask the TV to show its PIN. */
    fun startPairing() {
        if (_pairingUi.value == TvPairingUi.Starting || _pairingUi.value == TvPairingUi.Finishing) return
        stopConnection()
        closePairing()
        _pairingUi.value = TvPairingUi.Starting
        pairJob = viewModelScope.launch(Dispatchers.IO) {
            _pairingUi.value = try {
                val tv = store.volumeTv ?: throw Stop("Choose the TV in Settings > TV first.")
                val identity = _identity.value ?: throw Stop("Import the TV's certificate in Settings > TV first.")
                val tls = VidaaTls(identity)
                // The protocol version decides the login scheme; when the TV does not say, all are tried.
                val protocol = runCatching { vidaaProtocol(LanHttp(port = VIDAA_INFO_PORT).get(tv.host, VIDAA_INFO_PATH)) }.getOrNull()
                // An id of this phone's own, so two phones never share a session; a TV that refuses it gets its own
                // MAC address as the id (the one way that was tried on a real TV, 2026-12-12).
                val clients = listOfNotNull(newVidaaClient { kotlin.random.Random.nextLong() }, tv.mac?.let(::vidaaMac))
                var opened: VidaaSession? = null
                attempts@ for (client in clients) {
                    for (auth in vidaaAuthOrder(protocol)) {
                        val login = vidaaLogin(client, now(), auth)
                        val socket = tls.open(tv.host, pin = null)
                        val pin = VidaaTls.fingerprint(socket.session.peerCertificates[0] as java.security.cert.X509Certificate)
                        try {
                            opened = VidaaSession(socket, login, ::onPairingMessage) {
                                // The TV hung up while the PIN was awaited.
                                if (pairingLogin === login && _pairingUi.value is TvPairingUi.WaitingForPin) {
                                    _pairingUi.value = TvPairingUi.Failed("The TV closed the connection. Try again.")
                                }
                            }
                            pairingLogin = login
                            pairingPin = pin
                            break@attempts
                        } catch (_: VidaaRefusedException) {
                            continue
                        }
                    }
                }
                val s = opened ?: throw Stop("The TV refused the login.")
                pairingSession = s
                s.publish(s.topics.connect, VidaaTopics.CONNECT_PAYLOAD)
                TvPairingUi.WaitingForPin()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Stop) {
                TvPairingUi.Failed(e.message!!)
            } catch (e: VidaaException) {
                TvPairingUi.Failed(e.message ?: "The certificate cannot be used.")
            } catch (_: NotLanException) {
                TvPairingUi.Failed("The TV's address is not on your home network.")
            } catch (_: SSLException) {
                TvPairingUi.Failed("The TV rejected the certificate.")
            } catch (_: Exception) {
                TvPairingUi.Failed("Can't reach the TV. It must be on, on the same Wi-Fi.")
            }
        }
    }

    private fun onPairingMessage(topic: String, payload: String) {
        vidaaPinAccepted(topic, payload)?.let { pinAnswer.complete(it) }
        vidaaToken(topic, payload, now())?.let { tokenAnswer.complete(it) }
    }

    /** The PIN from the TV's screen. The TV's dialog closes after a few seconds, so this is sent at once. */
    fun submitPin(pin: String) {
        val s = pairingSession ?: return
        val login = pairingLogin ?: return
        val certificate = pairingPin ?: return
        val payload = VidaaTopics.pinPayload(pin) ?: return
        if (_pairingUi.value !is TvPairingUi.WaitingForPin) return
        _pairingUi.value = TvPairingUi.Finishing
        pairJob = viewModelScope.launch(Dispatchers.IO) {
            _pairingUi.value = try {
                pinAnswer = CompletableDeferred()
                tokenAnswer = CompletableDeferred()
                s.publish(s.topics.authCode, payload)
                if (withTimeoutOrNull(10_000) { pinAnswer.await() } != true) {
                    // Wrong or too late: ask for a new PIN on the same connection.
                    s.publish(s.topics.connect, VidaaTopics.CONNECT_PAYLOAD)
                    TvPairingUi.WaitingForPin(wrong = true)
                } else {
                    s.publish(s.topics.getToken, VidaaTopics.tokenPayload(""))
                    s.publish(s.topics.authClose, "")
                    val token = withTimeoutOrNull(10_000) { tokenAnswer.await() }
                    if (token == null) {
                        TvPairingUi.Failed("The TV accepted the PIN but sent no token. Try again.")
                    } else {
                        savePairing(VidaaPairing(login.clientId, login.username, token, certificate))
                        closePairing()
                        TvPairingUi.None
                    }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                TvPairingUi.Failed("The TV closed the connection. Try again.")
            }
            if (_pairingUi.value == TvPairingUi.None) reconnect()
        }
    }

    fun cancelPairing() {
        pairJob?.cancel()
        closePairing()
        _pairingUi.value = TvPairingUi.None
        reconnect()
    }

    private fun closePairing() {
        pairingLogin = null
        pairingSession?.close()
        pairingSession = null
    }

    /** Forgets the pairing on this phone (the TV keeps its own list of paired devices). */
    fun forget() {
        stopConnection()
        savePairing(null)
    }

    override fun onCleared() {
        session?.close()
        pairingSession?.close()
    }
}
