package io.github.mikachu1302.homehub.tv

import io.github.mikachu1302.homehub.ui.BackKey
import io.github.mikachu1302.homehub.ui.LocalBack
import io.github.mikachu1302.homehub.ui.glowIf
import io.github.mikachu1302.homehub.ui.glowStyle

import io.github.mikachu1302.homehub.ui.LocalTerm
import io.github.mikachu1302.homehub.ui.cornered
import io.github.mikachu1302.homehub.ui.keyH
import io.github.mikachu1302.homehub.ui.pane
import io.github.mikachu1302.homehub.ui.Palette
import io.github.mikachu1302.homehub.ui.glow
import io.github.mikachu1302.homehub.ui.TTextButton
import io.github.mikachu1302.homehub.ui.Glyph
import io.github.mikachu1302.homehub.ui.Solid
import io.github.mikachu1302.homehub.ui.Triangle

import android.Manifest
import android.content.pm.PackageManager
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.PagerState
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.rememberCoroutineScope
import kotlinx.coroutines.launch
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle

@Composable
fun RemoteScreen(tv: PairedTv, vm: RemoteViewModel, onAddApp: () -> Unit, onSwitchToTv: () -> Unit) {
    val link by vm.link.collectAsStateWithLifecycle()
    val state by vm.tvState.collectAsStateWithLifecycle()
    val apps by vm.apps.collectAsStateWithLifecycle()
    val voice by vm.voice.collectAsStateWithLifecycle()
    val context = LocalContext.current
    val term = LocalTerm.current

    // Keyboard bar: null = closed, otherwise the id of the session (a new id resets the field).
    var keyboard by remember { mutableStateOf<Int?>(null) }
    var keyboardInitial by remember { mutableStateOf("") }
    var sessions by remember { mutableIntStateOf(0) }
    fun openKeyboard(initial: String) {
        keyboardInitial = initial
        keyboard = ++sessions
    }
    // The TV asked for the keyboard (a text field got focus): open ours with that field's text.
    LaunchedEffect(state.keyboardRequests) {
        if (state.keyboardRequests > 0) openKeyboard(state.textField?.value.orEmpty())
    }
    BackHandler(enabled = keyboard != null) { keyboard = null }

    val pager = rememberPagerState { PadPage.entries.size }

    val micPermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { }
    fun micDown() {
        if (context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) vm.startVoice()
        else micPermission.launch(Manifest.permission.RECORD_AUDIO)
    }

    val chips = statusChips(link, state, voice, term.palette)
    // The stick keeps reporting the last app after it went off: only an app on a stick that is on is "open".
    val currentApp = state.appPackage?.takeIf { state.on != false }?.let { shortcutForPackage(it, state.appLabel) }
    val on = state.on == true
    val powerLabel = "Power, " + when (state.on) { true -> "on"; false -> "off"; null -> "state unknown" }
    // The TV's own volume when it is set up, else whatever the stick reports (nothing, on this one).
    val volume = shownVolume(vm)

    BoxWithConstraints(Modifier.fillMaxSize()) {
        // The screen fits without scrolling: the pad pages take the space the rest leaves. Only a
        // very short window falls back to scrolling with a fixed-size pad.
        val tight = maxHeight < 640.dp
        val scroll = rememberScrollState()
        Column(
            Modifier.fillMaxSize()
                .then(if (tight) Modifier.verticalScroll(scroll) else Modifier)
                // Extra room below: the home-gesture area reaches higher than the system bar's own inset.
                .padding(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 24.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            if (term.crt) {
                CrtHeader(tv, vm, chips, on, powerLabel)
            } else {
                GlassHeader(tv, vm, chips, on, powerLabel)
            }

            AppRow(apps, currentApp, vm, onAddApp)

            // Swipe sideways: D-pad, number pad, more keys.
            HorizontalPager(
                state = pager,
                modifier = (if (tight) Modifier.height(280.dp) else Modifier.weight(1f)).fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
            ) { index ->
                CompositionLocalProvider(LocalSwipeable provides true) {
                    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        when (PadPage.entries[index]) {
                            PadPage.Pad -> if (term.crt) CrtPad(vm) else GlassDial(vm)
                            PadPage.Numbers -> Keypad(vm)
                            PadPage.More -> MoreKeysPage(vm)
                        }
                    }
                }
            }
            PagerDots(pager)

            // A touch that starts a home swipe from the bottom edge must not press a key.
            CompositionLocalProvider(LocalSwipeable provides true) {
                Row(
                    Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Rocker(
                        title = when {
                            volume == null -> "VOL"
                            volume.muted -> "MUTED"
                            else -> "VOL ${volume.level}"
                        },
                        upLabel = "Volume up", upKey = Key.VOLUME_UP,
                        downLabel = "Volume down", downKey = Key.VOLUME_DOWN,
                        vm = vm,
                    )
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(if (term.crt) 6.dp else 8.dp)) {
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            // The same places as on the TV page: Home, Menu, Back; below them Keyboard, Mic, Mute.
                            ClusterKey("HOME", "Home", "home", vm, Key.HOME)
                            ClusterKey("MENU", "Menu", "menu", vm, Key.MENU)
                            ClusterKey("BACK", "Back", "back", vm, Key.BACK)
                        }
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            ClusterKey("KBD", "Keyboard", "kbd", vm, null, active = keyboard != null,
                                onClick = { if (keyboard == null) openKeyboard("") else keyboard = null })
                            ClusterKey(
                                "MIC", "Voice search, hold to talk", "mic", vm, null,
                                active = voice == VoiceUi.Listening, activeColor = term.palette.action,
                                onDown = ::micDown, onUp = vm::stopVoice,
                            )
                            ClusterKey(
                                "MUTE", "Mute, " + if (volume?.muted == true) "on" else "off",
                                if (volume?.muted == true) "speaker-off" else "speaker", vm, Key.VOLUME_MUTE,
                                active = volume?.muted == true, activeColor = term.palette.action,
                            )
                        }
                        // Home Hub: the key to the TV page on the left (one column), Play/Pause beside it (two).
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            RemoteButton(
                                "Switch to the TV page", null, vm, Modifier.weight(1f).height(keyH(56.dp)),
                                shape = if (term.square) null else RoundedCornerShape(28.dp), onClick = onSwitchToTv,
                            ) { color -> Text("TV", color = color, fontSize = if (term.crt) 13.sp else 15.sp, fontWeight = if (term.crt) FontWeight.Normal else FontWeight.SemiBold, maxLines = 1) }
                            RemoteButton(
                                "Play or pause", Key.PLAY_PAUSE, vm, Modifier.weight(2f).height(keyH(56.dp)),
                                look = Look.Primary, shape = if (term.square) null else RoundedCornerShape(28.dp),
                            ) { color ->
                                if (term.crt) Text("PLAY/PAUSE", color = color, fontSize = 15.sp, maxLines = 1, softWrap = false, style = glowStyle(color))
                                else Glyph("play", color, Modifier.size(26.dp))
                            }
                        }
                    }
                    Rocker("CH", "Channel up", Key.CHANNEL_UP, "Channel down", Key.CHANNEL_DOWN, vm)
                }
            }
        }
        keyboard?.let { id ->
            key(id) {
                KeyboardBar(
                    initial = keyboardInitial,
                    label = state.textField?.label.orEmpty(),
                    vm = vm,
                    onClose = { keyboard = null },
                    modifier = Modifier.align(Alignment.BottomCenter),
                )
            }
        }
    }
}

// ------------------------------------------------------------------ status

/** A status chip; with [glyph] (Home Hub) the glass style shows only that icon, [text] is what screen readers say. */
internal data class Chip(val text: String, val color: Color, val dot: Boolean = true, val glyph: String? = null)

private fun statusChips(link: Link, state: TvState, voice: VoiceUi, p: Palette): List<Chip> = buildList {
    when (voice) {
        VoiceUi.Listening -> add(Chip("listening…", p.action))
        VoiceUi.Starting -> add(Chip("starting voice…", p.dim))
        VoiceUi.Unavailable -> add(Chip("voice not available right now", p.warn))
        VoiceUi.Idle -> Unit
    }
    when (link) {
        // Home Hub: no "tv on/off" chip, so the open app fits in the same row; the power key glows while the stick is on.
        Link.Connected -> add(Chip("connected", p.primary, glyph = "link"))
        // Connecting says so in words: the same link icon in another colour would rely on colour alone.
        Link.Connecting -> add(Chip("connecting…", p.dim))
        Link.Retrying -> add(Chip("can't reach the TV, retrying (tap to retry now)", p.warn, glyph = "link-off"))
        Link.PinChanged -> add(Chip("certificate changed, pair again", p.warn))
        Link.PairAgain -> add(Chip("the stick doesn't know this phone, pair again (Settings > Android TV)", p.warn))
        Link.Idle -> add(Chip("not connected", p.dim, glyph = "link-off"))
    }
    state.appPackage?.takeIf { state.on != false }?.let { add(Chip(shortcutForPackage(it, state.appLabel).name, p.action, dot = false)) }
}


internal fun statusLine(chips: List<Chip>, separator: Color): AnnotatedString = buildAnnotatedString {
    chips.forEachIndexed { i, chip ->
        if (i > 0) withStyle(SpanStyle(color = separator)) { append("  ·  ") }
        withStyle(SpanStyle(color = chip.color)) { append(chip.text.uppercase()) }
    }
}

// ------------------------------------------------------------------ headers

@Composable
private fun CrtHeader(
    tv: PairedTv, vm: RemoteViewModel, chips: List<Chip>, on: Boolean,
    powerLabel: String,
) {
    val p = LocalTerm.current.palette
    // Home Hub: no settings key here (Settings > Android TV); the small back key where it was.
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
        LocalBack.current?.let { BackKey(it) }
        Column(Modifier.weight(1f).clickable(onClick = vm::retry)) {
            TvSwitcher(tv, vm)
            Text(statusLine(chips, p.dim), fontSize = 14.sp, lineHeight = 16.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        RemoteButton(powerLabel, Key.POWER, vm, Modifier.size(52.dp), active = on) {
            Text("PWR", color = it, fontSize = 13.sp, style = glowIf(on, it))
        }
    }
}

@Composable
private fun GlassHeader(
    tv: PairedTv, vm: RemoteViewModel, chips: List<Chip>, on: Boolean,
    powerLabel: String,
) {
    // Home Hub: no settings key here (Settings > Android TV); the small back key where it was.
    val back = LocalBack.current
    Row(
        Modifier.fillMaxWidth().pane(cornered(RoundedCornerShape(20.dp))).padding(start = if (back == null) 16.dp else 12.dp, end = 12.dp, top = 12.dp, bottom = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        back?.let { BackKey(it) }
        Column(Modifier.weight(1f).clickable(onClick = vm::retry)) {
            TvSwitcher(tv, vm)
            // Home Hub: one line that never wraps; chips shrink to the space left and end in "…".
            Row(Modifier.padding(top = 6.dp), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                chips.forEach { StatusChip(it, if (it.glyph == null) Modifier.weight(1f, fill = false) else Modifier) }
            }
        }
        RemoteButton(powerLabel, Key.POWER, vm, Modifier.size(46.dp), shape = cornered(CircleShape), active = on) {
            Glyph("power", it, Modifier.size(22.dp))
        }
    }
}

@Composable
internal fun StatusChip(chip: Chip, modifier: Modifier = Modifier) {
    if (chip.glyph != null) {
        // Home Hub: the connection as an icon in a small round badge; the words stay for screen readers.
        Box(
            Modifier
                .size(22.dp)
                .background(chip.color.copy(alpha = 0.12f), cornered(CircleShape))
                .border(1.dp, chip.color.copy(alpha = 0.5f), cornered(CircleShape))
                .semantics { contentDescription = chip.text },
            contentAlignment = Alignment.Center,
        ) { Glyph(chip.glyph, chip.color, Modifier.size(13.dp), strokeWidth = 2.4f) }
        return
    }
    Row(
        modifier
            .background(chip.color.copy(alpha = 0.12f), cornered(CircleShape))
            .border(1.dp, chip.color.copy(alpha = 0.5f), cornered(CircleShape))
            .padding(horizontal = 9.dp, vertical = 2.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (chip.dot) {
            Box(Modifier.padding(end = 5.dp).size(6.dp).background(chip.color, CircleShape))
        }
        Text(chip.text, color = chip.color, fontSize = 12.sp, lineHeight = 14.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** The TV's name; tap it to switch to another paired TV or add one. */
@Composable
private fun TvSwitcher(active: PairedTv, vm: RemoteViewModel) {
    val term = LocalTerm.current
    val p = term.palette
    val tvs by vm.tvs.collectAsStateWithLifecycle()
    var open by remember { mutableStateOf(false) }
    Box {
        Row(
            Modifier
                .clip(RoundedCornerShape(8.dp))
                .semantics { contentDescription = "TV: ${active.name}. Switch TV"; role = Role.Button }
                .clickable { open = true },
            verticalAlignment = Alignment.CenterVertically,
        ) {
            val nameColor = if (term.crt) p.primary else p.text
            Text(
                if (term.crt) "> ${active.name}" else active.name,
                color = nameColor, fontWeight = FontWeight.Bold, fontSize = if (term.crt) 15.sp else 15.sp,
                maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false),
                style = glowIf(term.crt, nameColor),
            )
            Glyph("down", nameColor, Modifier.padding(start = 4.dp).size(16.dp), strokeWidth = 2.6f)
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            tvs.forEach { tv ->
                DropdownMenuItem(
                    text = { Text(tv.name) },
                    leadingIcon = { if (tv == active) Glyph("check", p.primary, Modifier.size(18.dp), 2.8f) },
                    onClick = {
                        open = false
                        vm.selectTv(tv)
                    },
                )
            }
            DropdownMenuItem(
                text = { Text("Add a TV…") },
                onClick = {
                    open = false
                    vm.beginAddTv()
                },
            )
        }
    }
}

// ------------------------------------------------------------------ app row

@Composable
internal fun AppRow(apps: List<AppShortcut>, current: AppShortcut?, vm: RemoteViewModel, onAddApp: () -> Unit) {
    val term = LocalTerm.current
    val p = term.palette
    val haptic = LocalHapticFeedback.current
    val haptics = LocalSettings.current.haptics
    val tileSize = if (term.crt) 60.dp else 58.dp
    LazyRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(if (term.crt) 8.dp else 10.dp)) {
        items(apps) { app ->
            Column(
                Modifier
                    .width(68.dp)
                    .clip(RoundedCornerShape(8.dp))
                    .semantics { contentDescription = "Open ${app.name} on the TV"; role = Role.Button }
                    .clickable {
                        if (haptics) haptic.performHapticFeedback(HapticFeedbackType.VirtualKey)
                        vm.launch(app.link)
                    }
                    .padding(vertical = 4.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                AppTile(app.name, Modifier.size(tileSize), current = current?.link == app.link)
                Text(
                    if (term.crt) app.name.uppercase() else app.name,
                    fontSize = 11.sp, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center,
                )
            }
        }
        // The last entry of the list adds an app (managing and reordering are in Settings).
        item {
            val label = "Add"
            Column(
                Modifier
                    .width(68.dp)
                    .clip(RoundedCornerShape(8.dp))
                    .semantics { contentDescription = "Add an app shortcut"; role = Role.Button }
                    .clickable(onClick = onAddApp)
                    .padding(vertical = 4.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Box(
                    Modifier.size(tileSize).pane(if (term.square) RoundedCornerShape(0.dp) else RoundedCornerShape(percent = 30)),
                    contentAlignment = Alignment.Center,
                ) { Glyph("plus", p.dim, Modifier.size(26.dp), strokeWidth = 2.4f) }
                Text(
                    if (term.crt) label.uppercase() else label,
                    fontSize = 11.sp, maxLines = 1, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center,
                )
            }
        }
    }
}

// ------------------------------------------------------------------ pads

@Composable
internal fun CrtPad(vm: RemoteViewModel) {
    BoxWithConstraints(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        val cell = minOf(92.dp, (maxHeight - 12.dp) / 3, (maxWidth - 12.dp) / 3)
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
            RemoteButton("Up", Key.UP, vm, Modifier.size(cell), repeat = true) { Triangle("up", it) }
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                RemoteButton("Left", Key.LEFT, vm, Modifier.size(cell), repeat = true) { Triangle("left", it) }
                RemoteButton("OK", Key.CENTER, vm, Modifier.size(cell), hold = true, look = Look.Action, strong = true) {
                    Text("OK", color = it, fontSize = 26.sp, fontWeight = FontWeight.Bold, style = glowStyle(it))
                }
                RemoteButton("Right", Key.RIGHT, vm, Modifier.size(cell), repeat = true) { Triangle("right", it) }
            }
            RemoteButton("Down", Key.DOWN, vm, Modifier.size(cell), repeat = true) { Triangle("down", it) }
        }
    }
}

@Composable
internal fun GlassDial(vm: RemoteViewModel) {
    val p = LocalTerm.current.palette
    BoxWithConstraints(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        // 272 dp when there is room (the glow around the ring needs a little air), smaller otherwise.
        val dial = minOf(272.dp, maxHeight - 16.dp, maxWidth - 16.dp)
        val s = dial / 272.dp
        val arrow = 64.dp * s
        val edge = 10.dp * s
        Box(
            Modifier
                .size(dial)
                .drawBehind {
                    val r = size.minDimension / 2
                    val center = Offset(r, r)
                    // Soft glow, then the ring fading between the two accents, then the dark face.
                    drawCircle(p.action.copy(alpha = 0.10f), radius = r + 2.dp.toPx(), style = Stroke(16.dp.toPx()))
                    drawCircle(p.primary.copy(alpha = 0.10f), radius = r - 2.dp.toPx(), style = Stroke(8.dp.toPx()))
                    drawCircle(Brush.radialGradient(listOf(p.surface, p.bg), center = center, radius = r), radius = r - 2.dp.toPx())
                    // The ring fades between the two accents, or runs through the rainbow (Pride).
                    val ring = p.stripes?.let { it + it.first() } ?: listOf(p.primary, p.action, p.primary)
                    drawCircle(
                        Brush.sweepGradient(ring, center = center),
                        radius = r - 2.dp.toPx(), style = Stroke(4.dp.toPx()),
                    )
                },
            contentAlignment = Alignment.Center,
        ) {
            RemoteButton("Up", Key.UP, vm, Modifier.align(Alignment.TopCenter).padding(top = edge).size(arrow), repeat = true, ghost = true, shape = CircleShape) {
                Glyph("up", it, Modifier.size(32.dp), 2.4f)
            }
            RemoteButton("Down", Key.DOWN, vm, Modifier.align(Alignment.BottomCenter).padding(bottom = edge).size(arrow), repeat = true, ghost = true, shape = CircleShape) {
                Glyph("down", it, Modifier.size(32.dp), 2.4f)
            }
            RemoteButton("Left", Key.LEFT, vm, Modifier.align(Alignment.CenterStart).padding(start = edge).size(arrow), repeat = true, ghost = true, shape = CircleShape) {
                Glyph("left", it, Modifier.size(32.dp), 2.4f)
            }
            RemoteButton("Right", Key.RIGHT, vm, Modifier.align(Alignment.CenterEnd).padding(end = edge).size(arrow), repeat = true, ghost = true, shape = CircleShape) {
                Glyph("right", it, Modifier.size(32.dp), 2.4f)
            }
            RemoteButton("OK", Key.CENTER, vm, Modifier.size(100.dp * s), hold = true, look = Look.Action, strong = true, shape = CircleShape) {
                Text("OK", color = it, fontSize = 22.sp, fontWeight = FontWeight.Bold)
            }
        }
    }
}

@Composable
internal fun Keypad(vm: RemoteViewModel) {
    val term = LocalTerm.current
    val gap = if (term.crt) 6.dp else 8.dp
    // Rows share the height of the page (at most 4 x 64 dp), so the pad fits whatever room there is.
    Column(Modifier.fillMaxWidth().heightIn(max = 280.dp).fillMaxHeight(), verticalArrangement = Arrangement.spacedBy(gap)) {
        for (row in 0..2) {
            Row(Modifier.fillMaxWidth().weight(1f), horizontalArrangement = Arrangement.spacedBy(gap)) {
                for (col in 0..2) {
                    val n = row * 3 + col + 1
                    RemoteButton("Digit $n", Key.DIGIT_0 + n, vm, Modifier.weight(1f).fillMaxHeight()) {
                        Text("$n", color = it, fontSize = 24.sp)
                    }
                }
            }
        }
        Row(Modifier.fillMaxWidth().weight(1f), horizontalArrangement = Arrangement.spacedBy(gap)) {
            RemoteButton("TV input", Key.TV, vm, Modifier.weight(1f).fillMaxHeight(), look = Look.Primary) { Text("TV", color = it, fontSize = 20.sp) }
            RemoteButton("Digit 0", Key.DIGIT_0, vm, Modifier.weight(1f).fillMaxHeight()) { Text("0", color = it, fontSize = 24.sp) }
            RemoteButton("Menu", Key.MENU, vm, Modifier.weight(1f).fillMaxHeight(), look = Look.Primary) { Text("MENU", color = it, fontSize = 18.sp) }
        }
    }
}

/** The pages of the big area under the app row, in swipe order. */
private enum class PadPage(val label: String) { Pad("Pad"), Numbers("Numbers"), More("More keys") }

/** The little pager: one dot per page, the current one a longer bar. Tapping a dot goes to that page. */
@Composable
private fun PagerDots(state: PagerState) {
    val term = LocalTerm.current
    val p = term.palette
    val scope = rememberCoroutineScope()
    Row(Modifier.height(24.dp), horizontalArrangement = Arrangement.spacedBy(2.dp), verticalAlignment = Alignment.CenterVertically) {
        PadPage.entries.forEachIndexed { index, entry ->
            val selected = state.currentPage == index
            val width by animateDpAsState(if (selected) 22.dp else 8.dp, label = "dot")
            Box(
                Modifier
                    .size(width = 36.dp, height = 24.dp)
                    .semantics {
                        role = Role.Tab
                        this.selected = selected
                        contentDescription = "${entry.label}, page ${index + 1} of ${PadPage.entries.size}"
                    }
                    .clickable { scope.launch { state.animateScrollToPage(index) } },
                contentAlignment = Alignment.Center,
            ) {
                Box(
                    Modifier
                        .size(width = width, height = 8.dp)
                        .background(
                            if (selected) p.primary else p.border,
                            if (term.square) RoundedCornerShape(0.dp) else CircleShape,
                        ),
                )
            }
        }
    }
}

/**
 * Playback, TV and colour keys, and the stick's sleep/wake: five rows of four (see [MORE_KEYS]);
 * with a TV chosen in Settings, a sixth row switches that TV on (Wake-on-LAN).
 */
@Composable
internal fun MoreKeysPage(vm: RemoteViewModel) {
    val gap = if (LocalTerm.current.crt) 6.dp else 8.dp
    val tv by vm.audioTv.collectAsStateWithLifecycle()
    val context = LocalContext.current
    Column(Modifier.fillMaxWidth().heightIn(max = 340.dp).fillMaxHeight(), verticalArrangement = Arrangement.spacedBy(gap)) {
        MORE_KEYS.forEach { row ->
            Row(Modifier.fillMaxWidth().weight(1f), horizontalArrangement = Arrangement.spacedBy(gap)) {
                row.forEach { key ->
                    RemoteButton(key.description, key.code, vm, Modifier.weight(1f).fillMaxHeight(), repeat = key.repeat) { color ->
                        when {
                            key.glyph != null -> Solid(key.glyph, color, Modifier.size(24.dp))
                            key.color != null -> Box(Modifier.size(width = 30.dp, height = 12.dp).background(key.color, RoundedCornerShape(3.dp)))
                            else -> Text(key.label, color = color, fontSize = 13.sp, maxLines = 1)
                        }
                    }
                }
            }
        }
        // Home Hub: the TV's Wake-on-LAN key moved to the TV (IR) page, next to its IR power key.
    }
}

// ------------------------------------------------------------------ bottom controls

/** A key of the 3 x 3 cluster: a text label in the CRT style, an icon in the glass style. */
@Composable
internal fun RowScope.ClusterKey(
    label: String,
    description: String,
    glyph: String,
    vm: RemoteViewModel,
    keyCode: Int?,
    active: Boolean = false,
    activeColor: Color? = null,
    onClick: (() -> Unit)? = null,
    onDown: (() -> Unit)? = null,
    onUp: (() -> Unit)? = null,
) {
    val term = LocalTerm.current
    if (term.crt) {
        RemoteButton(
            description, keyCode, vm, Modifier.weight(1f).height(keyH(56.dp)), active = active, activeColor = activeColor,
            onClick = onClick, onDown = onDown, onUp = onUp,
        ) { Text(label, color = it, fontSize = 13.sp, maxLines = 1, softWrap = false, style = glowIf(active, it)) }
    } else {
        Box(Modifier.weight(1f), contentAlignment = Alignment.Center) {
            RemoteButton(
                description, keyCode, vm, Modifier.size(56.dp), active = active, activeColor = activeColor,
                shape = cornered(CircleShape), onClick = onClick, onDown = onDown, onUp = onUp,
            ) { Glyph(glyph, it, Modifier.size(24.dp)) }
        }
    }
}

@Composable
private fun Rocker(
    title: String,
    upLabel: String, upKey: Int,
    downLabel: String, downKey: Int,
    vm: RemoteViewModel,
) {
    val term = LocalTerm.current
    val p = term.palette
    if (term.crt) {
        Column(Modifier.width(72.dp).height(keyH(184.dp)), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.SpaceBetween) {
            RemoteButton(upLabel, upKey, vm, Modifier.fillMaxWidth().height(keyH(66.dp)), repeat = true, look = Look.Primary) {
                Text("+", color = it, fontSize = 30.sp, fontWeight = FontWeight.Bold, style = glowStyle(it))
            }
            Text(title, color = p.dim, fontSize = 12.sp, maxLines = 1)
            RemoteButton(downLabel, downKey, vm, Modifier.fillMaxWidth().height(keyH(66.dp)), repeat = true, look = Look.Primary) {
                Text("−", color = it, fontSize = 30.sp, fontWeight = FontWeight.Bold, style = glowStyle(it))
            }
        }
    } else {
        Column(
            Modifier.width(74.dp).height(keyH(188.dp)).pane(cornered(RoundedCornerShape(37.dp))).padding(6.dp),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.SpaceBetween,
        ) {
            RemoteButton(upLabel, upKey, vm, Modifier.size(60.dp), repeat = true, look = Look.Primary, shape = cornered(CircleShape)) {
                Text("+", color = it, fontSize = 24.sp, fontWeight = FontWeight.Bold)
            }
            Text(title, color = p.dim, fontSize = 11.sp, maxLines = 1)
            RemoteButton(downLabel, downKey, vm, Modifier.size(60.dp), repeat = true, look = Look.Primary, shape = cornered(CircleShape)) {
                Text("−", color = it, fontSize = 24.sp, fontWeight = FontWeight.Bold)
            }
        }
    }
}

// ------------------------------------------------------------------ keyboard

/** An invisible character that is always in the field, so backspace has something to delete. */
private const val SENTINEL = "​"

/**
 * Typing here is mirrored on the TV's focused text field, character by character.
 * Docked above the phone's keyboard so the remote stays usable.
 */
@Composable
private fun KeyboardBar(
    initial: String,
    label: String,
    vm: RemoteViewModel,
    onClose: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val term = LocalTerm.current
    val p = term.palette
    // What we believe the TV's field holds. The field shows SENTINEL + mirror.
    var mirror by remember { mutableStateOf(initial) }
    val focus = remember { FocusRequester() }
    val keyboard = LocalSoftwareKeyboardController.current
    val shown = SENTINEL + mirror
    val shape = if (term.square) RoundedCornerShape(0.dp) else RoundedCornerShape(topStart = 20.dp, topEnd = 20.dp)
    Surface(
        modifier.fillMaxWidth().imePadding().border(if (term.crt) 2.dp else 1.dp, if (term.crt) p.primary else p.primary.copy(alpha = 0.4f), shape),
        color = p.surface, shape = shape,
    ) {
        Row(Modifier.padding(horizontal = 12.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            OutlinedTextField(
                value = TextFieldValue(shown, selection = TextRange(shown.length)),
                onValueChange = { v ->
                    val raw = v.text
                    val content = if (raw.startsWith(SENTINEL)) raw.drop(1) else raw
                    when {
                        // Backspace over the sentinel with nothing typed: delete on the TV.
                        raw.isEmpty() && mirror.isEmpty() -> vm.press(Key.DEL)
                        content != mirror -> {
                            vm.typed(mirror, content)
                            mirror = content
                        }
                    }
                },
                label = { Text(label.ifBlank { "Type on the TV" }) },
                singleLine = true,
                shape = term.controlShape,
                modifier = Modifier.weight(1f).focusRequester(focus),
                keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, imeAction = ImeAction.Send),
                keyboardActions = KeyboardActions(onSend = {
                    vm.press(Key.ENTER)
                    onClose()
                }),
            )
            TTextButton(onClick = onClose) { Text("Close") }
        }
    }
    LaunchedEffect(Unit) {
        focus.requestFocus()
        keyboard?.show()
    }
}
