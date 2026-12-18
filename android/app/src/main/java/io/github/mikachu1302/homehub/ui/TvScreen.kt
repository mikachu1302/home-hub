package io.github.mikachu1302.homehub.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import io.github.mikachu1302.homehub.core.BlockKind
import io.github.mikachu1302.homehub.tv.Chip
import io.github.mikachu1302.homehub.tv.StatusChip
import io.github.mikachu1302.homehub.tv.statusLine
import androidx.compose.foundation.clickable
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import io.github.mikachu1302.homehub.core.VidaaKey
import io.github.mikachu1302.homehub.core.VidaaSource
import io.github.mikachu1302.homehub.core.VidaaTvState

/** What the TV page needs from outside: the TV chosen in Settings > TV, Wake-on-LAN (tv-remote's), messages, Settings. */
class TvPageLinks(
    /** A TV is chosen in Settings > TV (its address is where the remote connects to). */
    val tvChosen: Boolean,
    /** Sends Wake-on-LAN; false when no MAC address is set. */
    val wake: () -> Boolean,
    val message: (String) -> Unit,
    val openSettings: () -> Unit,
    /** The key at the bottom that goes straight to the Android TV page. */
    val openAndroidTv: () -> Unit,
)

/**
 * The TV page: the Hisense TV over its own remote protocol (docs/PROTOCOLS.md), laid out like the Android TV page
 * (docs/DESIGN.md). Until the TV is chosen, the certificate imported and the phone paired, it says what is missing;
 * pairing runs here. Connected while the page is visible and the app in front.
 */
@Composable
fun TvScreen(title: String, vm: TvViewModel, links: TvPageLinks) {
    val certificate by vm.certificate.collectAsStateWithLifecycle()
    val paired by vm.pairedFlow.collectAsStateWithLifecycle()
    val pairing by vm.pairingUi.collectAsStateWithLifecycle()
    val link by vm.link.collectAsStateWithLifecycle()
    BackHandler(enabled = pairing != TvPairingUi.None) { vm.cancelPairing() }
    ConnectTvWhileVisible(vm)
    val wake = {
        links.message(
            if (links.wake()) "Wake signal sent (works when the TV is fully in standby)" else "Set the TV's MAC address in Settings > TV",
        )
    }
    when {
        pairing != TvPairingUi.None -> PairingScreen(title, pairing, vm)
        !links.tvChosen -> SetupScreen(title, "TV not set up yet") {
            Text("Choose the TV in Settings > TV first.")
            TButton(onClick = links.openSettings, modifier = Modifier.fillMaxWidth().height(56.dp)) { Text("Open Settings > TV") }
        }
        certificate == null -> SetupScreen(title, "Certificate missing") {
            Text("Import the TV's certificate in Settings > TV.")
            TButton(onClick = links.openSettings, modifier = Modifier.fillMaxWidth().height(56.dp)) { Text("Open Settings > TV") }
        }
        !paired || link == TvLink.PairAgain || link == TvLink.CertificateChanged -> SetupScreen(
            title,
            when {
                !paired -> "Not paired yet"
                link == TvLink.CertificateChanged -> "TV certificate changed, pair again"
                else -> "Pairing ran out, pair again"
            },
        ) {
            Text("The TV must be on. It shows a 4-digit PIN for a few seconds.")
            TButton(onClick = vm::startPairing, modifier = Modifier.fillMaxWidth().height(56.dp)) { Text(if (paired) "Pair again" else "Pair with the TV") }
            TOutlinedButton(onClick = wake, modifier = Modifier.fillMaxWidth().height(52.dp)) { Text("Wake the TV (Wake-on-LAN)") }
        }
        else -> TvRemote(title, vm, link, wake, links.message, links.openAndroidTv)
    }
}

/** Connected while a page with the TV's keys is shown and the app is started; closed when either goes away. */
@Composable
fun ConnectTvWhileVisible(vm: TvViewModel) {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    DisposableEffect(lifecycle) {
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_START -> vm.onForeground()
                Lifecycle.Event.ON_STOP -> vm.onBackground()
                else -> Unit
            }
        }
        lifecycle.addObserver(observer)
        onDispose {
            lifecycle.removeObserver(observer)
            vm.onBackground()
        }
    }
}

/** The connection in a few words and its colour (never colour alone: the words differ). */
@Composable
fun tvStatus(link: TvLink, state: VidaaTvState): Pair<String, Color> {
    val p = LocalTerm.current.palette
    return when (link) {
        TvLink.Connected -> when {
            state.on == false -> "Connected · TV in standby" to p.dim
            state.showing != null -> "Connected · ${state.showing}" to p.primary
            else -> "Connected" to p.primary
        }
        TvLink.Connecting -> "Connecting…" to p.dim
        TvLink.Retrying -> "Can't reach the TV (off?), retrying" to p.warn
        TvLink.PairAgain -> "Pairing ran out, pair again on the TV page" to p.warn
        TvLink.CertificateChanged -> "TV certificate changed, pair again on the TV page" to p.warn
        TvLink.Idle -> "Not connected" to p.dim
    }
}

// ------------------------------------------------------------------ the remote

private enum class TvPad(val label: String) { Pad("Pad"), Inputs("Inputs") }

@Composable
private fun TvRemote(title: String, vm: TvViewModel, link: TvLink, wake: () -> Unit, message: (String) -> Unit, openAndroidTv: () -> Unit) {
    val term = LocalTerm.current
    val reported by vm.state.collectAsStateWithLifecycle()
    val state = withShownVolume(reported, vm)
    val connected = link == TvLink.Connected
    val pager = rememberPagerState { TvPad.entries.size }
    BoxWithConstraints(Modifier.fillMaxSize()) {
        // Fits without scrolling; only a very short window scrolls, with a fixed-size pad (tv-remote's rule).
        val tight = maxHeight < 600.dp
        // As wide as the "TV" key on the Android TV page, whose cluster sits between two rockers (the user's call).
        val rocker = if (term.crt) 72.dp else 74.dp
        val switchWidth = (maxWidth - 32.dp - rocker * 2 - 16.dp - 6.dp) / 3
        Column(
            Modifier.fillMaxSize()
                .then(if (tight) Modifier.verticalScroll(rememberScrollState()) else Modifier)
                .padding(start = 16.dp, end = 16.dp, top = Dimens.topPadding, bottom = 24.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            TvHeader(title, link, state, vm::retry) {
                // Power needs the connection; without it the only thing that can switch the TV on is Wake-on-LAN.
                val on = state.on == true
                val label = "Power, " + when (state.on) { true -> "on"; false -> "standby"; null -> "state unknown" }
                RemoteButton(
                    label, Modifier.size(HeaderKeySize), shape = if (term.square) null else CircleShape, active = on,
                    onPress = {
                        if (!vm.press(VidaaKey.POWER)) {
                            message("TV not connected. Trying Wake-on-LAN instead.")
                            wake()
                        }
                    },
                ) {
                    if (term.crt) Text("PWR", color = it, fontSize = 13.sp, maxLines = 1, style = glowIf(on, it)) else Glyph("power", it, Modifier.size(22.dp))
                }
            }

            // Swipe sideways: the D-pad, then the TV's inputs by name.
            HorizontalPager(
                state = pager,
                modifier = (if (tight) Modifier.height(280.dp) else Modifier.weight(1f)).fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
            ) { index ->
                CompositionLocalProvider(LocalSwipeable provides true) {
                    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        when (TvPad.entries[index]) {
                            TvPad.Pad -> TvDPad(vm)
                            TvPad.Inputs -> TvInputs(state, connected, vm)
                        }
                    }
                }
            }
            PagerDots(pager, names = TvPad.entries.map { it.label }, flagColours = false)

            // A touch that starts a home swipe from the bottom edge must not press a key.
            CompositionLocalProvider(LocalSwipeable provides true) {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    TvRocker(state, vm)
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(if (term.crt) 6.dp else 8.dp)) {
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            TvClusterKey(VidaaKey.HOME, "HOME", "home", vm)
                            TvClusterKey(VidaaKey.MENU, "MENU", "menu", vm)
                            TvClusterKey(VidaaKey.BACK, "BACK", "back", vm)
                        }
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            // Wake-on-LAN (tv-remote's "TV on"): a network packet, the one key that works while the
                            // TV is in deep standby and nothing answers.
                            RemoteButton(
                                "Wake the TV (Wake-on-LAN)", Modifier.weight(1f).height(keyH(56.dp)), look = Look.Primary,
                                shape = if (term.square) null else RoundedCornerShape(28.dp), onClick = wake,
                            ) {
                                Text(if (term.crt) "WAKE" else "Wake", color = it, fontSize = if (term.crt) 13.sp else 15.sp, fontWeight = if (term.crt) FontWeight.Normal else FontWeight.SemiBold, maxLines = 1)
                            }
                            TvKey(VidaaKey.EXIT, vm, Modifier.weight(1f).height(keyH(56.dp)), shape = if (term.square) null else RoundedCornerShape(28.dp), description = "Exit the menu") {
                                Text(if (term.crt) "EXIT" else "Exit", color = it, fontSize = if (term.crt) 13.sp else 15.sp, fontWeight = if (term.crt) FontWeight.Normal else FontWeight.SemiBold, maxLines = 1)
                            }
                            val muted = state.muted == true
                            TvClusterKey(
                                VidaaKey.MUTE, "MUTE", if (muted) "speaker-off" else "speaker", vm, active = muted, activeColor = term.palette.action,
                                description = "Mute, " + when (state.muted) { true -> "on"; false -> "off"; null -> "state unknown" },
                            )
                        }
                        // The key to the Android TV page on the left, as wide as that page's key back to here, and
                        // Input in the rest of the row.
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            RemoteButton(
                                "Switch to the Android TV page", Modifier.width(switchWidth).height(keyH(56.dp)),
                                shape = if (term.square) null else RoundedCornerShape(28.dp), onClick = openAndroidTv,
                            ) {
                                Text("ATV", color = it, fontSize = if (term.crt) 13.sp else 15.sp, fontWeight = if (term.crt) FontWeight.Normal else FontWeight.SemiBold, maxLines = 1)
                            }
                            TvKey(
                                VidaaKey.INPUT, vm, Modifier.weight(1f).height(keyH(56.dp)), look = Look.Primary,
                                shape = if (term.square) null else RoundedCornerShape(28.dp), description = "Input menu on the TV",
                            ) { color ->
                                Text(if (term.crt) "INPUT" else "Input", color = color, fontSize = 17.sp, fontWeight = if (term.crt) FontWeight.Normal else FontWeight.SemiBold, maxLines = 1, style = glowIf(term.crt, color))
                            }
                        }
                    }
                }
            }
        }
    }
}

/**
 * The remote's header, drawn like the Android TV page's (tv/RemoteScreen.kt): the connection as a link icon in the
 * glass style (the words stay for screen readers) and as a text line in the CRT style, then what is on screen as a
 * chip. Tapping the status retries now.
 */
@Composable
private fun TvHeader(title: String, link: TvLink, state: VidaaTvState, onRetry: () -> Unit, power: @Composable () -> Unit) {
    val term = LocalTerm.current
    val p = term.palette
    val chips = buildList {
        when (link) {
            TvLink.Connected -> add(Chip("connected", p.primary, glyph = "link"))
            // Connecting says so in words: the same link icon in another colour would rely on colour alone.
            TvLink.Connecting -> add(Chip("connecting…", p.dim))
            TvLink.Retrying -> add(Chip("can't reach the TV, retrying (tap to retry now)", p.warn, glyph = "link-off"))
            else -> add(Chip("not connected", p.dim, glyph = "link-off"))
        }
        if (link == TvLink.Connected) {
            if (state.on == false) add(Chip("standby", p.dim, dot = false))
            else state.showing?.let { add(Chip(it, p.action, dot = false)) }
        }
    }
    val back = LocalBack.current
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        if (term.crt) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
                back?.let { BackKey(it) }
                Column(Modifier.weight(1f).clickable(onClick = onRetry)) {
                    Text("> " + title.uppercase(), color = p.primary, fontSize = 18.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, style = glowStyle(p.primary), modifier = Modifier.semantics { heading() })
                    Text(statusLine(chips, p.dim), fontSize = 14.sp, lineHeight = 16.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                power()
            }
        } else {
            Row(
                Modifier.fillMaxWidth().pane(cornered(RoundedCornerShape(20.dp))).padding(12.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically,
            ) {
                back?.let { BackKey(it) }
                Column(Modifier.weight(1f).clickable(onClick = onRetry)) {
                    Text(title, color = p.text, fontSize = 17.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.semantics { heading() })
                    Row(Modifier.padding(top = 6.dp), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                        chips.forEach { StatusChip(it, if (it.glyph == null) Modifier.weight(1f, fill = false) else Modifier) }
                    }
                }
                power()
            }
        }
        FlagLine()
    }
}

/**
 * While the volume keys go to the amplifier (Settings > TV), the page shows no level and no mute state: the amplifier
 * reports nothing, and the TV's own numbers would be about a volume the keys do not change.
 */
@Composable
private fun withShownVolume(state: VidaaTvState, vm: TvViewModel): VidaaTvState {
    val settings by androidx.lifecycle.viewmodel.compose.viewModel<io.github.mikachu1302.homehub.tv.RemoteViewModel>().settings.collectAsStateWithLifecycle()
    return if (settings.ampVolume && vm.amp?.ready == true) state.copy(volume = null, muted = null) else state
}

/** One of the TV's keys; arrows and volume [repeat] while held. */
@Composable
private fun TvKey(
    key: VidaaKey,
    vm: TvViewModel,
    modifier: Modifier,
    repeat: Boolean = false,
    look: Look = Look.Normal,
    active: Boolean = false,
    activeColor: Color? = null,
    shape: Shape? = null,
    description: String = key.label,
    /** Called when the key could not be sent (the TV is not connected). */
    onUnsent: (() -> Unit)? = null,
    content: @Composable (Color) -> Unit,
) = RemoteButton(
    description, modifier, repeat = repeat, look = look, active = active, activeColor = activeColor, shape = shape,
    onPress = { if (!vm.press(key)) onUnsent?.invoke() }, content = content,
)

/** tv-remote's cluster key: a text key in the CRT style, an icon key in the glass style (both as wide as the column). */
@Composable
private fun RowScope.TvClusterKey(
    key: VidaaKey, crtText: String, glyph: String, vm: TvViewModel,
    active: Boolean = false, activeColor: Color? = null, description: String = key.label, onUnsent: (() -> Unit)? = null,
) {
    val term = LocalTerm.current
    if (term.crt) {
        TvKey(key, vm, Modifier.weight(1f).height(keyH(56.dp)), active = active, activeColor = activeColor, description = description, onUnsent = onUnsent) {
            Text(crtText, color = it, fontSize = 13.sp, maxLines = 1, softWrap = false, style = glowIf(active, it))
        }
    } else {
        // As wide as Wake and Exit: one size for every key of the cluster.
        TvKey(
            key, vm, Modifier.weight(1f).height(keyH(56.dp)), active = active, activeColor = activeColor,
            shape = if (term.square) null else RoundedCornerShape(28.dp), description = description, onUnsent = onUnsent,
        ) {
            Glyph(glyph, it, Modifier.size(24.dp))
        }
    }
}

@Composable
private fun TvDPad(vm: TvViewModel) = DPad(enabled = true, repeatEveryMs = 150) { key, _ ->
    vm.press(
        when (key) {
            PadKey.Up -> VidaaKey.UP
            PadKey.Down -> VidaaKey.DOWN
            PadKey.Left -> VidaaKey.LEFT
            PadKey.Right -> VidaaKey.RIGHT
            PadKey.Ok -> VidaaKey.OK
        },
    )
}

/** tv-remote's VOL rocker; the title is the level the TV reports ("VOL 46", "MUTED"), plain "VOL" until it does. */
@Composable
private fun TvRocker(state: VidaaTvState, vm: TvViewModel) {
    val term = LocalTerm.current
    val title = when {
        state.muted == true -> "MUTED"
        state.volume != null -> "VOL ${state.volume}"
        else -> "VOL"
    }
    if (term.crt) {
        Column(Modifier.width(72.dp).height(keyH(184.dp)), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.SpaceBetween) {
            TvKey(VidaaKey.VOLUME_UP, vm, Modifier.fillMaxWidth().height(keyH(66.dp)), repeat = true, look = Look.Primary) {
                Text("+", color = it, fontSize = 30.sp, fontWeight = FontWeight.Bold, style = glowStyle(it))
            }
            Text(title, color = term.palette.dim, fontSize = 12.sp, maxLines = 1)
            TvKey(VidaaKey.VOLUME_DOWN, vm, Modifier.fillMaxWidth().height(keyH(66.dp)), repeat = true, look = Look.Primary) {
                Text("−", color = it, fontSize = 30.sp, fontWeight = FontWeight.Bold, style = glowStyle(it))
            }
        }
    } else {
        Column(
            Modifier.width(74.dp).height(keyH(188.dp)).pane(cornered(RoundedCornerShape(37.dp))).padding(6.dp),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.SpaceBetween,
        ) {
            TvKey(VidaaKey.VOLUME_UP, vm, Modifier.size(60.dp), repeat = true, look = Look.Primary, shape = cornered(CircleShape)) {
                Text("+", color = it, fontSize = 24.sp, fontWeight = FontWeight.Bold)
            }
            Text(title, color = term.palette.dim, fontSize = 11.sp, maxLines = 1)
            TvKey(VidaaKey.VOLUME_DOWN, vm, Modifier.size(60.dp), repeat = true, look = Look.Primary, shape = cornered(CircleShape)) {
                Text("−", color = it, fontSize = 24.sp, fontWeight = FontWeight.Bold)
            }
        }
    }
}

/**
 * The TV's inputs under the names the user gave them on the TV, two to a row; the one in use is lit once the TV
 * reports it. A key sends the TV's own id of that input.
 */
@Composable
private fun TvInputs(state: VidaaTvState, connected: Boolean, vm: TvViewModel) {
    val term = LocalTerm.current
    val gap = if (term.crt) 6.dp else 8.dp
    if (state.sources.isEmpty()) {
        Text(
            if (connected) "The TV has not listed its inputs yet." else "The TV lists its inputs once it is connected.",
            color = term.palette.dim, fontSize = 14.sp,
        )
        return
    }
    val rows = state.sources.chunked(2)
    Column(Modifier.fillMaxWidth().heightIn(max = 76.dp * rows.size).fillMaxHeight(), verticalArrangement = Arrangement.spacedBy(gap)) {
        rows.forEach { row ->
            Row(Modifier.fillMaxWidth().weight(1f), horizontalArrangement = Arrangement.spacedBy(gap)) {
                row.forEach { source -> InputKey(source, source.id == state.sourceId, vm, Modifier.weight(1f).fillMaxHeight()) }
                if (row.size == 1) Box(Modifier.weight(1f))
            }
        }
    }
}

@Composable
private fun InputKey(source: VidaaSource, inUse: Boolean, vm: TvViewModel, modifier: Modifier) {
    val term = LocalTerm.current
    val plain = source.name.ifEmpty { source.id }
    val named = !source.label.equals(plain, ignoreCase = true)
    RemoteButton(
        "Switch to ${source.label}" + (if (named) " ($plain)" else "") + if (inUse) ", in use" else "",
        modifier, active = inUse, shape = if (term.square) null else RoundedCornerShape(20.dp),
        onPress = { vm.selectSource(source.id) },
    ) { color ->
        Column(Modifier.padding(horizontal = 8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Text(
                if (term.crt) source.label.uppercase() else source.label, color = color, fontSize = 16.sp,
                fontWeight = if (term.crt) FontWeight.Normal else FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis,
                style = glowIf(term.crt && inUse, color),
            )
            if (named) Text(plain, color = term.palette.dim, fontSize = 11.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

// ------------------------------------------------------------------ custom-page blocks

/** The TV's blocks on a custom page (ids `tv_ir_…` from when they went over IR; now the network, like the TV page). */
@Composable
fun TvBlock(kind: BlockKind, vm: TvViewModel, wake: () -> Boolean) {
    val term = LocalTerm.current
    val gap = if (term.crt) 6.dp else 8.dp
    val reported by vm.state.collectAsStateWithLifecycle()
    val state = withShownVolume(reported, vm)
    when (kind) {
        BlockKind.TV_IR_PAD -> {
            Box(Modifier.fillMaxWidth().height(250.dp), contentAlignment = Alignment.Center) { TvDPad(vm) }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(gap)) {
                TvClusterKey(VidaaKey.HOME, "HOME", "home", vm)
                TvClusterKey(VidaaKey.MENU, "MENU", "menu", vm)
                TvClusterKey(VidaaKey.BACK, "BACK", "back", vm)
            }
        }
        BlockKind.TV_IR_KEYS -> Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(gap)) {
            val on = state.on == true
            TvClusterKey(
                VidaaKey.POWER, "PWR", "power", vm, active = on,
                description = "Power, " + when (state.on) { true -> "on"; false -> "standby"; null -> "state unknown" },
                onUnsent = { wake() },
            )
            TvClusterKey(VidaaKey.INPUT, "INPUT", "input", vm, description = "Input menu on the TV")
            val muted = state.muted == true
            TvClusterKey(VidaaKey.MUTE, "MUTE", if (muted) "speaker-off" else "speaker", vm, active = muted, activeColor = term.palette.action)
        }
        BlockKind.TV_IR_VOLUME -> Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            @Composable
            fun Key(key: VidaaKey, text: String) = TvKey(key, vm, Modifier.weight(1f).height(keyH(64.dp)), repeat = true, look = Look.Primary, shape = if (term.square) null else CircleShape) {
                Text(text, color = it, fontSize = 30.sp, fontWeight = FontWeight.Bold, style = glowIf(term.crt, it))
            }
            Key(VidaaKey.VOLUME_DOWN, "−")
            Text(
                when {
                    state.muted == true -> "MUTED"
                    state.volume != null -> "VOL ${state.volume}"
                    else -> "VOL"
                },
                color = term.palette.dim, fontSize = 12.sp, maxLines = 1,
            )
            Key(VidaaKey.VOLUME_UP, "+")
        }
        else -> Unit
    }
}

// ------------------------------------------------------------------ setting up and pairing

@Composable
private fun SetupScreen(title: String, status: String, back: (() -> Unit)? = null, content: @Composable () -> Unit) {
    Column(
        Modifier.fillMaxSize().verticalScroll(rememberScrollState())
            .padding(start = Dimens.screenPadding, end = Dimens.screenPadding, top = Dimens.topPadding, bottom = 32.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        PageHeader(title, status, leading = back?.let { { BackKey(it) } })
        content()
    }
}

@Composable
private fun PairingScreen(title: String, state: TvPairingUi, vm: TvViewModel) {
    val warn = LocalTerm.current.palette.warn
    SetupScreen(title, "Pairing", vm::cancelPairing) {
        when (state) {
            TvPairingUi.Starting -> Text("Contacting the TV…")
            is TvPairingUi.WaitingForPin -> {
                var pin by remember(state) { mutableStateOf("") }
                val focus = remember { FocusRequester() }
                Text("Enter the PIN shown on the TV.")
                if (state.wrong) Text("Wrong or too late. The TV shows a new PIN.", color = warn)
                OutlinedTextField(
                    value = pin,
                    onValueChange = { text ->
                        pin = text.filter { it.isDigit() }.take(4)
                        // The TV's dialog closes after a few seconds: no extra tap.
                        if (pin.length == 4) vm.submitPin(pin)
                    },
                    label = { Text("PIN") },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword),
                    modifier = Modifier.fillMaxWidth().focusRequester(focus),
                )
                LaunchedEffect(state) { focus.requestFocus() }
            }
            TvPairingUi.Finishing -> Text("Checking the PIN…")
            is TvPairingUi.Failed -> {
                Text("Pairing failed: ${state.message}", color = warn)
                TButton(onClick = vm::startPairing, modifier = Modifier.fillMaxWidth().height(56.dp)) { Text("Try again") }
            }
            TvPairingUi.None -> Unit
        }
        TTextButton(onClick = vm::cancelPairing) { Text("Cancel") }
    }
}
