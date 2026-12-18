package io.github.mikachu1302.homehub.tv

import io.github.mikachu1302.homehub.ui.LocalTerm
import io.github.mikachu1302.homehub.ui.pane
import io.github.mikachu1302.homehub.ui.TOutlinedButton
import io.github.mikachu1302.homehub.ui.TTextButton
import io.github.mikachu1302.homehub.ui.Glyph

import androidx.compose.foundation.layout.Arrangement
import kotlin.math.roundToInt
import androidx.compose.ui.zIndex
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.key
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.border
import androidx.compose.foundation.background
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.delay
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import androidx.compose.runtime.rememberCoroutineScope
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import io.github.mikachu1302.homehub.ui.TvViewModel

/**
 * tv-remote's settings screen, split over three Home Hub Settings pages (docs/DESIGN.md): Remote (how keys and the screen
 * behave on every control page), TV (the TV's network volume and Wake-on-LAN) and Android TV (paired sticks and app
 * shortcuts). Each page keeps tv-remote's frame: back key, large title, its sections and cards.
 */
@Composable
private fun TvSettingsFrame(title: String, onBack: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            BackButton(onBack)
            Text(title, fontSize = 24.sp, fontWeight = FontWeight.Bold)
        }
        content()
    }
}

/** Settings > Remote: haptics, keep awake and theater mode for every control page; smooth press for the stick. */
@Composable
fun RemoteSettingsPage(vm: RemoteViewModel, onBack: () -> Unit) {
    val settings by vm.settings.collectAsStateWithLifecycle()
    TvSettingsFrame("Remote", onBack) {
        Section("Keys and screen")
        SectionCard {
            SwitchRow("Haptic feedback", "Vibrate when a key is pressed.", settings.haptics) {
                vm.updateSettings { s -> s.copy(haptics = it) }
            }
            SwitchRow(
                "Keep screen awake",
                "The screen stays on while a control page is open.",
                settings.keepAwake,
            ) { vm.updateSettings { s -> s.copy(keepAwake = it) } }
            SwitchRow(
                "Theater mode",
                "Dims a control page when it is left alone.",
                settings.theater,
            ) { vm.updateSettings { s -> s.copy(theater = it) } }
        }
        Section("Android TV")
        SectionCard {
            SwitchRow(
                "Smooth press",
                "A held key repeats, like on a physical remote.",
                settings.smoothPress,
            ) { vm.updateSettings { s -> s.copy(smoothPress = it) } }
        }
    }
}

/**
 * Settings > TV: which TV it is (its address, volume over UPnP, Wake-on-LAN) and its remote control (the TV page):
 * the certificate import and the pairing. [onPair] goes to the TV page, where pairing runs.
 */
@Composable
fun TvSettingsPage(vm: RemoteViewModel, tv: TvViewModel, onPair: () -> Unit, onBack: () -> Unit) {
    val settings by vm.settings.collectAsStateWithLifecycle()
    TvSettingsFrame("TV", onBack) {
        val remotePaired by tv.pairedFlow.collectAsStateWithLifecycle()
        TvVolumeSection(settings, vm, remotePaired && tv.paired)
        TvRemoteSection(tv, onPair)
    }
}

/** The name the picker showed for [uri], for messages. */
private fun fileName(context: android.content.Context, uri: android.net.Uri): String = runCatching {
    context.contentResolver.query(uri, arrayOf(android.provider.OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
        if (c.moveToFirst()) c.getString(0) else null
    }
}.getOrNull() ?: "the file"

/** A picked file as text, or why it cannot be read (a file far larger than a certificate is refused). */
private fun readSmallText(context: android.content.Context, uri: android.net.Uri): Result<String> = runCatching {
    val input = context.contentResolver.openInputStream(uri) ?: throw java.io.IOException("the file did not open")
    input.use {
        val bytes = it.readNBytesCompat(64 * 1024 + 1)
        if (bytes.size > 64 * 1024) throw java.io.IOException("larger than 64 KB") else String(bytes)
    }
}

private fun java.io.InputStream.readNBytesCompat(limit: Int): ByteArray {
    val out = java.io.ByteArrayOutputStream()
    val buffer = ByteArray(4096)
    while (out.size() < limit) {
        val n = read(buffer, 0, minOf(buffer.size, limit - out.size()))
        if (n < 0) break
        out.write(buffer, 0, n)
    }
    return out.toByteArray()
}

/** The TV page's two prerequisites: Hisense's client certificate (imported from the user's file) and the pairing. */
@Composable
private fun TvRemoteSection(tv: TvViewModel, onPair: () -> Unit) {
    val context = LocalContext.current
    val certificate by tv.certificate.collectAsStateWithLifecycle()
    val paired by tv.pairedFlow.collectAsStateWithLifecycle()
    var error by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris ->
        if (uris.isEmpty()) return@rememberLauncherForActivityResult
        // Off the main thread: a cloud folder downloads the file first.
        scope.launch {
            error = withContext(Dispatchers.IO) {
                val texts = uris.map { readSmallText(context, it) }
                val failed = texts.indexOfFirst { it.isFailure }
                if (failed >= 0) {
                    val e = texts[failed].exceptionOrNull()
                    "Cannot read ${fileName(context, uris[failed])}: ${e?.message ?: e?.javaClass?.simpleName}"
                } else {
                    tv.importCertificate(texts.joinToString("\n") { it.getOrThrow() })
                }
            }
        }
    }
    Section(
        "Remote control",
        "Needs Hisense's client certificate: a PEM file with the certificate and its key. Stored encrypted, never shared. " +
            "Then pair on the TV page.",
    )
    SectionCard {
        Row(Modifier.fillMaxWidth().padding(vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text("Certificate", fontWeight = FontWeight.Medium)
                Text(certificate ?: "Not imported", fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            TTextButton(onClick = { picker.launch(arrayOf("*/*")) }) { Text(if (certificate == null) "Import" else "Replace") }
            if (certificate != null) TTextButton(onClick = { error = null; tv.removeCertificate() }) { Text("Remove") }
        }
        error?.let { Text("⚠ $it", fontSize = 12.sp, color = LocalTerm.current.palette.warn, modifier = Modifier.padding(bottom = 8.dp)) }
        Row(Modifier.fillMaxWidth().padding(vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text("Pairing", fontWeight = FontWeight.Medium)
                Text(if (paired) "Paired" else "Not paired", fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            TTextButton(onClick = onPair, enabled = certificate != null) { Text(if (paired) "Pair again" else "Pair") }
            if (paired) TTextButton(onClick = tv::forget) { Text("Forget") }
        }
    }
}

/**
 * Settings > Android TV: the paired sticks and the app shortcuts. [tv] is the stick in use (none yet: the list is
 * empty and "Pair a TV" pairs the first); [onAddTv] goes to the Android TV page, where finding and pairing run.
 */
@Composable
fun AndroidTvSettingsPage(tv: PairedTv?, vm: RemoteViewModel, onBack: () -> Unit, onApps: () -> Unit, onAddTv: () -> Unit) {
    val apps by vm.apps.collectAsStateWithLifecycle()
    TvSettingsFrame("Android TV", onBack) {
        Section("Connected TVs")
        val tvs by vm.tvs.collectAsStateWithLifecycle()
        SectionCard {
            tvs.forEach { item ->
                Row(Modifier.fillMaxWidth().padding(vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(item.name, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        if (item == tv) Text("In use", fontSize = 12.sp, color = MaterialTheme.colorScheme.primary)
                    }
                    if (item != tv) TTextButton(onClick = { vm.selectTv(item) }) { Text("Use") }
                    TTextButton(onClick = { vm.forgetTv(item) }) { Text("Forget") }
                }
            }
            TOutlinedButton(onClick = onAddTv, modifier = Modifier.padding(vertical = 8.dp)) { Text(if (tvs.isEmpty()) "Pair a TV…" else "Add a TV…") }
        }
        Section("Applications")
        NavRow("App Shortcuts", "${apps.size} apps", onApps)
    }
}

/** The TV's own volume and wake-up: pick the TV once, then the volume keys control it. */
@Composable
private fun TvVolumeSection(settings: RemoteSettings, vm: RemoteViewModel, remotePaired: Boolean) {
    val tv by vm.audioTv.collectAsStateWithLifecycle()
    val audio by vm.audio.collectAsStateWithLifecycle()
    var choosing by remember { mutableStateOf(false) }
    // The volume is read only while a remote page or this one is shown; give the first reading a moment.
    DisposableEffect(vm) {
        vm.showAudioStatus(true)
        onDispose { vm.showAudioStatus(false) }
    }
    var waited by remember { mutableStateOf(false) }
    LaunchedEffect(tv?.host) {
        waited = false
        delay(4_000)
        waited = true
    }
    Section(
        "Volume and power",
        "Once paired below, the volume keys use the TV's own remote. Before that they use UPnP, where the TV asks on screen " +
            "once. Wake-on-LAN needs the TV's MAC address and works from full standby, a few minutes after switching off.",
    )
    SectionCard {
        val current = tv
        Row(Modifier.fillMaxWidth().padding(vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(current?.name ?: "No TV chosen", fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                val status = when {
                    vm.ampTakesVolume() -> "Volume: the amplifier (IR Bridge)"
                    current == null -> "Volume: the stick"
                    // Paired below: the volume keys use the TV's own remote, and UPnP (which makes the TV ask) rests.
                    remotePaired && settings.tvVolume -> "Volume: the TV's own remote (paired below)"
                    settings.tvVolume && !current.hasRenderer -> "Remote only: pair below for its volume keys"
                    audio != null -> "Connected, volume ${audio?.level}"
                    !waited || !settings.tvVolume -> if (settings.tvVolume) "Checking…" else "Volume keys go to the stick"
                    else -> "Not answering (TV off?)"
                }
                Text(status, fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            TTextButton(onClick = { choosing = true }) { Text(if (current == null) "Choose" else "Change") }
            if (current != null) TTextButton(onClick = { vm.setAudioTv(null) }) { Text("Remove") }
        }
        Text("Volume keys control", fontWeight = FontWeight.Medium, modifier = Modifier.padding(top = 8.dp, bottom = 6.dp))
        val target = settings.volumeTarget
        io.github.mikachu1302.homehub.ui.ChoiceRow(VolumeTarget.entries, target, { it.label }) { t -> vm.updateSettings { s -> s.with(t) } }
        Text(
            when (target) {
                VolumeTarget.AMPLIFIER ->
                    if (vm.amp?.ready == true) "On the TV and Android TV pages, through the IR Bridge. The amplifier reports no level, so none is shown."
                    else "Set up the IR Bridge first (Settings > IR Bridge). Until then the keys go to the ${if (settings.tvVolume && current != null) "TV" else "stick"}."
                VolumeTarget.TV ->
                    if (current == null) "Choose the TV above first. Until then the keys go to the stick."
                    else "The TV's own remote once paired below, UPnP before that."
                VolumeTarget.STICK -> "The stick passes them on over HDMI."
            },
            fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = 6.dp, bottom = 4.dp),
        )
        if (current != null) {
            key(current.name) {
                var text by remember { mutableStateOf(current.mac.orEmpty()) }
                val valid = text.isBlank() || Wol.parseMac(text) != null
                OutlinedTextField(
                    value = text,
                    onValueChange = {
                        text = it
                        if (it.isBlank() || Wol.parseMac(it) != null) vm.setWakeAddress(it)
                    },
                    label = { Text("TV MAC address (Wake-on-LAN)") },
                    placeholder = { Text("AA:BB:CC:DD:EE:FF") },
                    isError = !valid,
                    supportingText = if (valid) null else ({ Text("Six pairs of hex digits, like AA:BB:CC:DD:EE:FF") }),
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth().padding(vertical = 8.dp),
                )
            }
        }
    }
    if (choosing) ChooseAudioTvDialog(vm, onDismiss = { choosing = false })
}

/** Searches the network for TVs with a UPnP renderer or a Hisense remote port; each is chosen with its own button. */
@Composable
private fun ChooseAudioTvDialog(vm: RemoteViewModel, onDismiss: () -> Unit) {
    val context = LocalContext.current
    var round by remember { mutableIntStateOf(0) }
    var found by remember { mutableStateOf<List<AudioTv>?>(null) }
    val previous by vm.audioTv.collectAsStateWithLifecycle()
    LaunchedEffect(round) {
        found = null
        found = runCatching { discoverAudioTvs(context) }.getOrDefault(emptyList())
    }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("Choose the TV") },
        text = {
            Column {
                val list = found
                when {
                    list == null -> Text("Searching…", color = MaterialTheme.colorScheme.onSurfaceVariant)
                    list.isEmpty() -> Text("Nothing found. The TV must be on and on the same Wi-Fi.", color = MaterialTheme.colorScheme.onSurfaceVariant)
                    else -> list.forEach { item ->
                        Row(Modifier.fillMaxWidth().padding(vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                            Column(Modifier.weight(1f)) {
                                Text(item.name, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                Text(
                                    if (item.hasRenderer) item.host else "${item.host} · remote only, no UPnP volume",
                                    fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                            TOutlinedButton(onClick = {
                                // Keep the wake address when the same TV is chosen again.
                                vm.setAudioTv(item.copy(mac = previous?.takeIf { it.name == item.name }?.mac))
                                onDismiss()
                            }) { Text("Use") }
                        }
                    }
                }
            }
        },
        confirmButton = { TTextButton(onClick = { round++ }) { Text("Search again") } },
        dismissButton = { TTextButton(onClick = onDismiss) { Text("Close") } },
    )
}

/** A bordered panel for a section's content, so every section starts with a box at the same distance below its headline. */
@Composable
private fun SectionCard(content: @Composable ColumnScope.() -> Unit) {
    val shape = LocalTerm.current.controlShape
    Column(
        Modifier
            .fillMaxWidth()
            .clip(shape)
            .border(1.dp, MaterialTheme.colorScheme.outline, shape)
            .padding(horizontal = 16.dp, vertical = 4.dp),
        content = content,
    )
}

/** A row that opens another screen: bordered, with a count and a chevron, so it reads as tappable. */
@Composable
private fun NavRow(title: String, subtitle: String, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val shape = LocalTerm.current.controlShape
    Row(
        Modifier
            .fillMaxWidth()
            .clip(shape)
            .border(1.dp, colors.outline, shape)
            .semantics { contentDescription = "$title, $subtitle"; role = Role.Button }
            .clickable(onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(title, fontWeight = FontWeight.Medium)
            Text(subtitle, fontSize = 12.sp, color = colors.onSurfaceVariant)
        }
        Glyph("right", colors.primary, Modifier.size(22.dp), strokeWidth = 2.6f)
    }
}

@Composable
private fun Section(title: String, info: String? = null) {
    var open by remember { mutableStateOf(false) }
    HorizontalDivider(Modifier.padding(top = 16.dp, bottom = 4.dp))
    // A fixed-height header with or without the info icon, so the gap to the content is the same
    // in every section (the icon's touch area overflows the row instead of making it taller).
    Row(Modifier.height(32.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(title, fontSize = 13.sp, color = MaterialTheme.colorScheme.primary, fontWeight = FontWeight.Bold)
        if (info != null) InfoButton(open, Modifier.requiredSize(40.dp)) { open = !open }
    }
    if (info != null && open) InfoText(info, Modifier.padding(bottom = 4.dp))
    Spacer(Modifier.height(6.dp))
}

/** A small "i" that unfolds an explanation: keeps the lists short, the detail one tap away. */
@Composable
private fun InfoButton(open: Boolean, modifier: Modifier = Modifier, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Box(
        modifier
            .size(40.dp)
            .clip(CircleShape)
            .semantics { contentDescription = if (open) "Hide details" else "Show details"; role = Role.Button }
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Glyph("info", if (open) colors.primary else colors.onSurfaceVariant, Modifier.size(18.dp))
    }
}

@Composable
private fun InfoText(text: String, modifier: Modifier = Modifier) {
    Text(text, fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = modifier)
}

@Composable
private fun SwitchRow(title: String, info: String, checked: Boolean, onChange: (Boolean) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxWidth()) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Row(Modifier.weight(1f), verticalAlignment = Alignment.CenterVertically) {
                Text(title, fontWeight = FontWeight.Medium, modifier = Modifier.weight(1f, fill = false))
                InfoButton(open) { open = !open }
            }
            Switch(checked = checked, onCheckedChange = onChange)
        }
        if (open) InfoText(info, Modifier.padding(bottom = 8.dp, end = 64.dp))
    }
}

/**
 * Everything about the app row in one place: your apps (drag to reorder, remove) and the apps to add.
 * A row in the lists does nothing when tapped; only its buttons change anything.
 */
@Composable
fun AppShortcutsScreen(vm: RemoteViewModel, onBack: () -> Unit) {
    val apps by vm.apps.collectAsStateWithLifecycle()
    val state by vm.tvState.collectAsStateWithLifecycle()
    var custom by remember { mutableStateOf(false) }

    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            BackButton(onBack)
            Text("App Shortcuts", fontSize = 24.sp, fontWeight = FontWeight.Bold)
        }

        PickerSection("Your apps (${apps.size})")
        if (apps.isEmpty()) {
            Text("None yet. Add some below.", fontSize = 13.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
        } else {
            Text("Drag the handle to reorder.", fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(bottom = 4.dp))
            ReorderableApps(apps, vm)
        }

        // Apps already in your list are not offered again: they are above, with their Remove button.
        // Whatever is open on the TV right now is offered too, even when it is not in the catalog.
        val open = state.appPackage?.takeIf { state.on != false }?.let { shortcutForPackage(it, state.appLabel) }
        if (open != null && apps.none { it.link == open.link }) {
            PickerSection("Open on your TV now")
            CatalogRow(open, subtitle = "Currently open") { vm.addApp(open) }
        }

        PickerSection("Add apps")
        val available = CATALOG.filter { entry -> apps.none { it.link == entry.link } }
        if (available.isEmpty()) {
            Text("All apps are in your list.", fontSize = 13.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        available.forEach { app -> CatalogRow(app, subtitle = null) { vm.addApp(app) } }

        PickerSection("Something else")
        TOutlinedButton(onClick = { custom = true }, modifier = Modifier.fillMaxWidth()) { Text("Add by link or package…") }
        TTextButton(onClick = vm::resetApps, modifier = Modifier.fillMaxWidth()) { Text("Reset to defaults") }
    }

    if (custom) {
        var name by remember { mutableStateOf("") }
        var link by remember { mutableStateOf("") }
        AlertDialog(
            onDismissRequest = { custom = false },
            title = { Text("Add by link or package") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("A web link or a package name, like com.netflix.ninja.", fontSize = 13.sp)
                    OutlinedTextField(name, { name = it }, label = { Text("Name") }, singleLine = true)
                    OutlinedTextField(link, { link = it.trim() }, label = { Text("Package name or link") }, singleLine = true)
                }
            },
            confirmButton = {
                TTextButton(
                    enabled = name.isNotBlank() && link.isNotBlank(),
                    onClick = {
                        vm.addApp(AppShortcut(name.trim(), customLink(link)))
                        custom = false
                    },
                ) { Text("Add") }
            },
            dismissButton = { TTextButton(onClick = { custom = false }) { Text("Cancel") } },
        )
    }
}

/**
 * The app list with drag handles: hold and drag a handle past its neighbours to move the app. Rows are
 * keyed by link, so the dragged row keeps its gesture while the list reorders under it. For TalkBack
 * each row offers "Move up" and "Move down" instead.
 */
@Composable
private fun ReorderableApps(apps: List<AppShortcut>, vm: RemoteViewModel) {
    val colors = MaterialTheme.colorScheme
    val shape = LocalTerm.current.controlShape
    val rowHeight = 64.dp
    val rowPx = with(LocalDensity.current) { rowHeight.toPx() }
    var dragging by remember { mutableStateOf<String?>(null) }
    var offset by remember { mutableFloatStateOf(0f) }
    val lastIndex by rememberUpdatedState(apps.lastIndex)

    Column {
        apps.forEachIndexed { index, app ->
            key(app.link) {
                val current by rememberUpdatedState(index)
                val isDragging = dragging == app.link
                Row(
                    Modifier
                        .fillMaxWidth()
                        .height(rowHeight)
                        .zIndex(if (isDragging) 1f else 0f)
                        .offset { IntOffset(0, if (isDragging) offset.roundToInt() else 0) }
                        .then(if (isDragging) Modifier.background(colors.surfaceVariant, shape).border(1.dp, colors.primary, shape) else Modifier)
                        .semantics {
                            customActions = listOf(
                                CustomAccessibilityAction("Move up") { vm.moveApp(current, -1); true },
                                CustomAccessibilityAction("Move down") { vm.moveApp(current, 1); true },
                            )
                        },
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Box(
                        Modifier
                            .size(48.dp)
                            .semantics { contentDescription = "Reorder ${app.name}" }
                            .pointerInput(app.link) {
                                detectDragGestures(
                                    onDragStart = {
                                        dragging = app.link
                                        offset = 0f
                                    },
                                    onDrag = { change, drag ->
                                        change.consume()
                                        offset += drag.y
                                        val target = (current + (offset / rowPx).roundToInt()).coerceIn(0, lastIndex)
                                        if (target != current) {
                                            vm.moveApp(current, target - current)
                                            offset -= (target - current) * rowPx
                                        }
                                    },
                                    onDragEnd = {
                                        dragging = null
                                        offset = 0f
                                    },
                                    onDragCancel = {
                                        dragging = null
                                        offset = 0f
                                    },
                                )
                            },
                        contentAlignment = Alignment.Center,
                    ) { Glyph("grip", colors.onSurfaceVariant, Modifier.size(22.dp)) }
                    AppTile(app.name, Modifier.size(40.dp))
                    Text(
                        app.name, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f).padding(horizontal = 12.dp),
                    )
                    TTextButton(
                        onClick = { vm.removeApp(current) },
                        contentPadding = PaddingValues(horizontal = 10.dp),
                        modifier = Modifier.semantics { contentDescription = "Remove ${app.name}" },
                    ) { Text("Remove", fontSize = 14.sp) }
                }
            }
        }
    }
}

@Composable
private fun PickerSection(title: String) {
    Text(
        title, fontSize = 13.sp, color = MaterialTheme.colorScheme.primary, fontWeight = FontWeight.Bold,
        modifier = Modifier.padding(top = 18.dp, bottom = 6.dp),
    )
}

/** An app that can be added. Only the button does anything: tapping the row does nothing. */
@Composable
private fun CatalogRow(app: AppShortcut, subtitle: String?, onAdd: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Row(Modifier.fillMaxWidth().padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        AppTile(app.name, Modifier.size(40.dp))
        Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
            Text(app.name, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (subtitle != null) Text(subtitle, fontSize = 12.sp, color = colors.onSurfaceVariant)
        }
        TOutlinedButton(
            onClick = onAdd,
            modifier = Modifier.widthIn(min = 96.dp).semantics { contentDescription = "Add ${app.name}" },
        ) { Text("Add") }
    }
}

/** The way back from a settings screen: a large icon button (a text link is a small target). */
@Composable
private fun BackButton(onClick: () -> Unit) {
    val term = LocalTerm.current
    val shape = if (term.square) term.controlShape else CircleShape
    Box(
        Modifier
            .size(52.dp)
            .clip(shape)
            .pane(shape)
            .semantics { contentDescription = "Back"; role = Role.Button }
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Glyph("arrow-left", MaterialTheme.colorScheme.primary, Modifier.size(26.dp), strokeWidth = 2.6f)
    }
}
