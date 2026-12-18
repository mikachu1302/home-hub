package io.github.mikachu1302.homehub.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import io.github.mikachu1302.homehub.core.CustomPage
import io.github.mikachu1302.homehub.core.VidaaTvState
import io.github.mikachu1302.homehub.tv.ConnectWhileVisible
import io.github.mikachu1302.homehub.tv.Link
import io.github.mikachu1302.homehub.tv.RemoteViewModel
import io.github.mikachu1302.homehub.tv.TvState
import io.github.mikachu1302.homehub.tv.shortcutForPackage
import io.github.mikachu1302.homehub.core.Section
import io.github.mikachu1302.homehub.core.defaultTitle
import io.github.mikachu1302.homehub.core.formatWatts
import io.github.mikachu1302.homehub.core.pageMenuId

/**
 * The start screen: one entry per built-in section and per custom page, in the user's order. "Edit" switches to a
 * list where entries are dragged into order and renamed, and new pages are added (docs/DESIGN.md).
 */
@Composable
fun MenuScreen(vm: HomeViewModel) {
    PollDevices(vm, withConfig = false)
    val p = LocalTerm.current.palette
    var editing by rememberSaveable { mutableStateOf(false) }
    // Back leaves edit mode first (registered after the app's own handler, so it wins).
    BackHandler(enabled = editing) { editing = false }
    var renaming by rememberSaveable { mutableStateOf<String?>(null) }
    // The custom page (menu id) whose delete is being confirmed.
    var deleting by rememberSaveable { mutableStateOf<String?>(null) }
    val switches = switchesSummary(vm, p)
    // The paired stick (tv-remote's view model, shared with the Android TV page).
    val stick = viewModel<RemoteViewModel>()
    val tvPaired = stick.paired.collectAsStateWithLifecycle().value?.name
    val stickLink = stick.link.collectAsStateWithLifecycle().value
    val stickState = stick.tvState.collectAsStateWithLifecycle().value
    val hisense = viewModel<TvViewModel>()
    val hisenseReady = hisense.pairedFlow.collectAsStateWithLifecycle().value && hisense.certificate.collectAsStateWithLifecycle().value != null
    val hisenseLink = hisense.link.collectAsStateWithLifecycle().value
    // While the volume keys go to the amplifier, the TV's own level says nothing about what is heard: not shown.
    val ampVolume = stick.settings.collectAsStateWithLifecycle().value.ampVolume && hisense.amp?.ready == true
    val hisenseState = hisense.state.collectAsStateWithLifecycle().value.let { if (ampVolume) it.copy(volume = null, muted = null) else it }
    // The status lines come from the TVs themselves: connected while the menu is open, nothing is sent.
    if (!editing) {
        ConnectWhileVisible(stick, statusOnly = true)
        ConnectTvWhileVisible(hisense)
    }
    // The IR bridge is one-way: nothing to report for the amplifier and the HDMI Switch once it is set up.
    val bridge = (if (vm.irBridge.isBlank()) "IR Bridge not set up" else "") to p.dim
    Column(
        Modifier.fillMaxSize().verticalScroll(rememberScrollState())
            .padding(start = Dimens.screenPadding, end = Dimens.screenPadding, top = Dimens.topPadding, bottom = 32.dp),
        verticalArrangement = Arrangement.spacedBy(Dimens.gap),
    ) {
        PageHeader(
            "Home Hub",
            trailing = {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    HeaderTextKey(if (editing) "Done editing the menu" else "Edit the menu", if (editing) "Done" else "Edit") { editing = !editing }
                    HeaderKey("Settings", "SET", "gear", onClick = { vm.open(Section.SETTINGS) })
                }
            },
        )
        if (editing) {
            ReorderableList(items = vm.menu, keyOf = { it }, nameOf = vm::menuTitle, onMove = vm::moveMenu) { id ->
                Text(vm.menuTitle(id), fontSize = 16.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                TTextButton(onClick = { renaming = id }) { Text("Rename") }
                // Only custom pages can go; the built-in pages stay (docs/DESIGN.md).
                if (vm.pages.any { pageMenuId(it) == id }) {
                    TTextButton(onClick = { deleting = id }) { Text("Delete", color = p.warn) }
                }
            }
            Text("Drag to reorder.", fontSize = 12.sp, color = p.dim)
            TOutlinedButton(
                onClick = {
                    val page = vm.newPage()
                    editing = false
                    vm.openPage(page.id)
                },
                modifier = Modifier.fillMaxWidth().height(52.dp),
            ) { Text("+ New page") }
            Text("Put keys from any device on one page.", fontSize = 12.sp, color = p.dim)
        } else {
            vm.menu.forEachIndexed { index, id ->
                val page = vm.pages.firstOrNull { pageMenuId(it) == id }
                if (page != null) {
                    MenuEntry(page.title, "pad", pageLine(page), p.dim, p.accent(index)) { vm.openPage(page.id) }
                } else {
                    val section = runCatching { Section.valueOf(id) }.getOrNull() ?: return@forEachIndexed
                    val (line, color) = when (section) {
                        Section.SWITCHES -> switches
                        Section.AMP, Section.HDMI -> bridge
                        Section.TV_IR -> if (hisenseReady) hisenseLine(hisenseLink, hisenseState, p) else "Not set up yet" to p.dim
                        Section.TV -> if (tvPaired != null) stickLine(stickLink, stickState, p) else "No stick paired yet" to p.dim
                        else -> "" to p.dim
                    }
                    MenuEntry(vm.title(section), glyphOf(section), line, color, p.accent(index)) { vm.open(section) }
                }
            }
        }
    }
    deleting?.let { id ->
        val page = vm.pages.firstOrNull { pageMenuId(it) == id }
        if (page == null) {
            deleting = null
        } else {
            AlertDialog(
                onDismissRequest = { deleting = null },
                title = { Text("Delete \"${page.title}\"?") },
                text = { Text("Devices are not affected.") },
                confirmButton = { TTextButton(onClick = { deleting = null; vm.deletePage(page.id) }) { Text("Delete", color = p.warn) } },
                dismissButton = { TTextButton(onClick = { deleting = null }) { Text("Cancel") } },
            )
        }
    }
    renaming?.let { id ->
        val page = vm.pages.firstOrNull { pageMenuId(it) == id }
        val section = runCatching { Section.valueOf(id) }.getOrNull()
        RenameDialog(
            current = vm.menuTitle(id),
            default = if (section != null) defaultTitle(section) else page?.title ?: "",
            onSave = { name ->
                if (page != null) {
                    if (name.isNotBlank()) vm.updatePage(page.copy(title = name.trim()))
                } else if (section != null) {
                    vm.renameSection(section, name)
                }
                renaming = null
            },
            onDismiss = { renaming = null },
        )
    }
}

/** The Hisense TV's menu line, from what it reports (core/Vidaa.kt): never a guess from a key that was sent. */
private fun hisenseLine(link: TvLink, state: VidaaTvState, p: Palette): Pair<String, Color> = when (link) {
    TvLink.Connected ->
        if (state.on == false) "Standby" to p.dim
        else listOfNotNull("On", state.showing, state.volume?.let { "Vol $it" }).joinToString(" · ") to p.primary
    TvLink.Retrying -> "Not reachable" to p.dim
    TvLink.PairAgain -> "⚠ Pair again" to p.warn
    TvLink.CertificateChanged -> "⚠ Certificate changed" to p.warn
    TvLink.Connecting, TvLink.Idle -> "Connecting…" to p.dim
}

/** The Android TV stick's menu line, from what the stick reports. */
private fun stickLine(link: Link, state: TvState, p: Palette): Pair<String, Color> = when (link) {
    Link.Connected -> when (state.on) {
        false -> "Off" to p.dim
        true -> listOfNotNull("On", state.appPackage?.let { shortcutForPackage(it, state.appLabel).name }).joinToString(" · ") to p.primary
        null -> "Connected" to p.dim
    }
    Link.Retrying -> "Not reachable" to p.dim
    Link.PinChanged -> "⚠ Certificate changed" to p.warn
    Link.PairAgain -> "⚠ Pair again" to p.warn
    Link.Connecting, Link.Idle -> "Connecting…" to p.dim
}

/** A custom page's menu line: what it holds, by device. */
private fun pageLine(page: CustomPage): String =
    if (page.blocks.isEmpty()) "Empty"
    else page.blocks.map { it.kind.title.substringBefore(" · ") }.distinct().joinToString(" · ")

/** The Switches line: "alive" colour when something is on, the warning colour when nothing answers. */
fun switchesSummary(vm: HomeViewModel, p: Palette): Pair<String, Color> {
    val outputs = vm.outputs
    val known = outputs.filter { it.reachable && it.status != null }
    val on = known.count { it.status?.on == true }
    val watts = known.sumOf { it.status?.watts ?: 0.0 }
    return when {
        outputs.isEmpty() -> "No devices yet" to p.dim
        vm.allUnreachable -> "⚠ Can't reach the devices" to p.warn
        known.isEmpty() -> "${outputs.size} outputs" to p.dim
        else -> "$on of ${outputs.size} on · ${formatWatts(watts)}" to if (on > 0) p.primary else p.dim
    }
}

private fun glyphOf(section: Section) = when (section) {
    Section.SWITCHES -> "power"
    Section.AMP -> "speaker"
    Section.HDMI -> "input"
    else -> "tv"
}

/** One entry: a pane with the section's icon (glass), its title and status line, and a chevron. */
@Composable
private fun MenuEntry(title: String, glyph: String, line: String, lineColor: Color, iconColor: Color, onClick: () -> Unit) {
    val term = LocalTerm.current
    val p = term.palette
    Row(
        Modifier
            .fillMaxWidth()
            .heightIn(min = Dimens.menuEntryHeight)
            .pane()
            .clip(term.controlShape)
            .semantics(mergeDescendants = true) { contentDescription = if (line.isBlank()) title else "$title, $line"; role = Role.Button }
            .clickable(onClick = onClick)
            // The CRT font is taller: less padding, so that every entry is the same height.
            .padding(horizontal = Dimens.rowPadding, vertical = if (term.crt) 6.dp else 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        if (!term.crt) {
            // The icon in the entry's accent: the primary colour, or the next flag colour in a palette with a flag.
            Box(
                Modifier.size(Dimens.iconBox).background(p.surface, cornered(CircleShape))
                    .border(1.dp, if (p.stripes != null) iconColor.copy(alpha = 0.55f) else p.primary.copy(alpha = 0.30f), cornered(CircleShape)),
                contentAlignment = Alignment.Center,
            ) {
                Glyph(glyph, iconColor, Modifier.size(22.dp))
            }
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(
                title, color = p.text, fontSize = if (term.crt) 22.sp else 19.sp,
                fontWeight = if (term.crt) FontWeight.Normal else FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
            if (line.isNotBlank()) Text(
                if (term.crt) line.uppercase() else line,
                color = lineColor,
                fontSize = 13.sp,
                style = glowIf(term.crt && lineColor == p.primary, lineColor),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        Glyph("right", p.primary, Modifier.size(22.dp), strokeWidth = 2.6f)
    }
}
