# Design

Decided 2026-11-17: Home Hub takes over the look of `tv-remote` unchanged, so the TV remote can move in later
without being redesigned. Its rules (tv-remote `AGENTS.md`, "Two styles, one layout") apply here too.

## Rules

- **Two styles, one layout.** *Neon CRT*: square keys, glow, scanlines, text labels, VT323. *Glass*: round keys,
  soft glow, a circular dial, icons, Fira Code. The user picks style, palette, scanlines, corners (Auto follows the style; Round or Square overrides it for keys, panes and chips; the glass dial stays a circle), background (Glow, Plain or Black), key size (the height of the keys on the remote pages and blocks: ×0.88, ×1, ×1.14) and text size (all text ×0.9, ×1, ×1.15) in Settings → Look (a preference, shared on request: docs/SHARING.md).
- **Everything reads `LocalTerm`** (style + palette) or the Material colour scheme made from it, never a hard-coded
  colour. CRT text is scaled up through the density's font scale (VT323 is drawn small), so sizes are plain `sp`.
- **Palette roles:** `primary` = alive (an output that is on, a successful send, + and −), `action` = the action
  (OK), `soft` = a quiet third colour, `warn` = problems (no connection, a failed or slow send). `PaletteTest`
  enforces contrast (text 7:1, other text 4.5:1, borders 3:1): a new palette must pass it.
- **All palettes are dark.** The phone's light/dark setting no longer changes the app; the system bars always get
  light icons.
- Colour is never the only signal (AGENTS.md): "On"/"Off" is written on the key, a send says ✓ or ✗.
- **Names are capitalised** (decided 2026-11-17): page, device and settings-page names are written in Title Case
  wherever they appear as a name – headings, menu entries, settings rows and in running text: "Android TV", "TV",
  "HDMI Switch", "IR Bridge", "App Shortcuts". Everything else stays sentence case: buttons, dialog titles
  ("Share setup", "Import setup?"), labels and messages. Short forms like "the bridge" stay lower case.

## How the Home Hub pages use it

**One header on every page**, tv-remote's (`PageHeader`): glass is one rounded pane with round keys on either side,
the title and a status chip (coloured dot and text) under it; CRT is a row with square keys, the title as "> NAME" in
the alive colour and an upper-case status line. Every page below the menu starts its header with a small back key (2026-11-17). Menu: Edit and Settings on the right;
Switches: Edit (order); Settings: tv-remote's settings header (back key, large title); IR pages: Power top right, as
tv-remote's PWR key (tried below the header and at the bottom: both felt wrong). In the Pride palette a thin rainbow line runs under the header.

| Page | Built from |
|---|---|
| Menu | one pane per section with its status line, only where there is something real to say (alive colour when something is on, warn when nothing answers), otherwise no line: Switches ("2 of 5 on · 40 W"), TV and Android TV (what the TV reports while the menu is open: "On · Console · Vol 18", "Standby", "Not reachable", "⚠ Pair again"; the menu connects to them for that, sends nothing and polls no volume), custom pages (their blocks); Amplifier and HDMI Switch have none (the IR bridge reports nothing); glass adds an icon |
| Switches | one pane per output; an output that is on glows in `primary`, the On/Off key is tv-remote's key with `active`. "Grid" (a preference) shows compact cards two to a row: tap the card to switch (on release), hold it for name, room, icon and timers |
| Amplifier | header with Power; one centered group: tv-remote's VOL rocker with Mute below it, and beside it on the right the input as an upright rocker of the same total height (up = next, down = previous) |
| Android TV | tv-remote's screens as they are (its header with the TV switcher and status chips, without the "tv on/off" chip so the open app fits in the row (the power key still glows while the stick is on), the connection as a link icon (glass; CRT keeps its text line), chips on one line that never wraps, app row, the swipeable pad / number pad / more keys, the bottom cluster, keyboard bar, find and pair: with the page header and its back key, the search starts on "Find TVs" or "Add a TV"), without its settings key. tv-remote's settings are split by what they belong to (2026-11-17): Settings > Remote (haptics for every key; keep-awake and theater mode on every control page; smooth press for the stick), Settings > TV (the TV's network volume and Wake-on-LAN MAC), Settings > Android TV (paired sticks, app shortcuts). The app row's "+" opens the app shortcuts, and back returns to the Android TV page |
| HDMI Switch | its own page and menu entry: inputs 1–5 and Next as large keys |
| TV | the Hisense TV over its own protocol (since 2026-12-12; over IR before), laid out like the Android TV page: header with the connection and what is on screen ("Connected · Console") and the Power key, lit while the TV reports it is on; in the middle a pager with two pages, tv-remote's D-pad (CRT cross / glass dial) and, one swipe to the right, **Inputs**: one key per input the TV lists, under the name set on the TV, two to a row, the one in use lit; at the bottom the VOL rocker with the reported level ("VOL 46", "MUTED"), the cluster Home, Menu, Back / Wake (Wake-on-LAN), Exit, Mute, and in the last row "ATV", a key straight to the Android TV page, with Input (the TV's input menu) beside it at twice its width (the Android TV page has "TV" and Play/Pause in the same places; the user's call, 2026-12-12: switching between the two without the menu). Until the TV is chosen, the certificate imported and the phone paired, the page says what is missing instead; pairing (a 4-digit PIN, sent at the fourth digit) runs on it |
| Settings | an overview with one row per topic and its summary (Devices, IR Bridge, Remote, TV, Android TV, Look, Share), each opening its own page; tv-remote's back key, cards, style cards and palette chips. Back goes page → overview → menu |
| Menu, Edit | the menu's own "Edit" key: drag entries into order, rename them, delete custom pages (with a confirmation; 2026-11-18), "+ New page" (decided 2026-11-17: order is changed on the menu itself, not in Settings) |

## Pride palette (decided 2026-11-17)

The Pride palette shows the flag beyond the dial ring: each menu icon, the page dots and the HDMI keys 1–5 take the
next flag colour (`Palette.accent`); a thin rainbow line runs under the page header (`FlagLine`); the glass background
glows in the flag's colours instead of only pink and light blue. Colours with a meaning stay: "on" is light blue, OK
is pink. Other palettes have no flag and are unchanged.

Menu names (default titles, 2026-11-17): **"Android TV"** is the stick's remote (from tv-remote, `Section.TV`), **"TV"**
is the Hisense TV itself (`Section.TV_IR`: the name is stored, so it stays from when the page went over IR). The user can rename both.

## Custom pages (decided 2026-11-17)

The user builds own pages from **ready-made blocks stacked top to bottom** (not a free grid of single keys): each block
lays itself out in both styles, so a page always looks right. The built-in pages (Amplifier, TV, HDMI Switch, Android TV)
**stay fixed**; custom pages are extra menu entries, ordered with the rest.

- Blocks (`BlockKind`): amplifier volume and mute; amplifier power and input; TV arrows, OK, home, menu, back; TV power,
  input, mute; TV volume (the TV's blocks talk to the TV over its own protocol since 2026-12-12; their ids still say
  `tv_ir_`); HDMI Switch inputs; one Shelly output; and the Android TV blocks (2026-11-17), pieces of
  tv-remote's remote with its own keys: app shortcuts, arrows and OK, power/home/back/menu/play, volume and mute (the
  TV's own volume when set up), number pad, playback and more keys. A page with Android TV blocks connects to the stick
  while it is shown, one with TV blocks to the TV; its status line then shows the connection (IR blocks: the last IR key). Each block once per section (a switch block once per output).
- A page has one or more **sections** (decided 2026-11-17). With more than one, everything under the header swipes
  sideways between them, with tv-remote's dots below; a touch on a key waits 100 ms to see whether it is a swipe
  (tv-remote's `LocalSwipeable`), so a swipe never presses a key. No fixed blocks for now.
- A page has the shared header (title, IR send status, "Edit"). Edit mode: name, one tab per section and
  "+ Section", "Remove section N" right under the tabs (with more than one section; moved there 2026-11-18, it was
  missed at the bottom), the section's block list (drag, Remove), "+ Add block", "Delete this page". A new page opens
  in edit mode.
- Pages are a preference (shared on request, docs/SHARING.md); a block's id never changes.

## Actions (decided 2026-11-18)

One key that runs several steps in order, for example "Android TV on, TV on, amp power, HDMI 2". The user's calls:

- An action is a **block on a custom page** ("Action · one key, your own steps"; as many per section as wanted): a wide
  key with the action's name and the steps in small print under it. It runs on release, so a swipe runs nothing.
- **The user builds the step list** (`core/Actions.kt`, `StepKind`): Android TV on / off; the TV over its own
  protocol (2026-12-12): TV on, TV off, TV input (one of the inputs the TV listed, by its name on the TV), TV mute,
  TV input menu, TV home; the IR keys the bridge has for the other devices (amp power, amp next/previous input, amp
  mute, HDMI 1–5, HDMI next; the TV's IR keys left the editor, steps saved with them still run),
  a Shelly output on / off, wait 1–30 s. Edit mode: "Steps" on the block opens the name and the list ("↑" moves a
  step up, "✕" removes it, "+ Step").
- **Amp power over IR toggles** (no discrete on code works, docs/PROTOCOLS.md): that step is sent as a toggle and
  labelled "(toggle)"; an "all on" action is meant for when the amp is off. **The TV is real on/off**: "TV on" does
  nothing when the TV reports it is on, presses power when it reports standby, and sends Wake-on-LAN when it does not
  answer (deep standby, or no pairing); "TV off" presses power only when the TV reports it is on, and says so when the
  TV cannot be reached. "TV input" waits for a TV that is just coming on. The stick is real
  on/off: the app reads its power state and presses power only when needed (the one-way wake/sleep key when the state
  is unknown).
- Running: the page header shows "Name: 2/5 Amp power (toggle)…", then "✓ Name sent" or "✗ Name: step: reason". A
  failed step does not stop the others. An IR step waits 300 ms before the next one; one action at a time; it runs on
  when the page is left. A page with stick steps connects to the stick while it is shown, like Android TV blocks.

## App icon (decided 2026-11-17)

A lowercase **h in CRT pixels** (a 7-unit grid, 6-unit pixels with a gap, like a monitor's dot mask) in the palette's
"alive" colour, with a **cursor block** in its action colour, on the palette's background; a faint outline gives the
CRT glow. In the Pride palette the h is a rainbow, each row in the next flag colour from top to bottom, with the pink
cursor. Chosen from three rounds of candidates (houses, then abstract shapes). As in tv-remote there is one icon per
palette and the launcher icon follows the colours (`ui/LauncherIcon.kt` enables one manifest alias). It switches when
the app goes to the background, never while it is open: disabling the alias the app was started from closes the app
on Samsung's launcher (found 2026-11-17; tv-remote switches after 1.5 s and has the same problem); a white version serves themed (monochrome) icons. After changing a palette run
`python3 tools/gen_launcher_icons.py`; `LauncherResourcesTest` fails until you do. Not taken over: tv-remote's five
Pride flag icons.

## Code

`ui/Theme.kt` (styles, palettes, fonts, glow, pane, background, scanlines, themed Material buttons) and `ui/Glyphs.kt`
are copies of tv-remote's `Theme.kt` and `Icons.kt` (only the package and the theme's name changed, plus a `tv`
glyph); `ui/Controls.kt` has tv-remote's `RemoteButton` without its TV connection, `ui/IrScreens.kt` its D-pad, dial,
rocker and cluster keys. When the TV remote moves in, its screens should need little more than an `onPress` in place of
`vm.press(keyCode)`.

Not taken over: the Pride flag icons. Haptics, smooth press, keep awake and theater mode came with the TV remote
(2026-11-17) and are in Settings > Remote.

Fonts: VT323 and Fira Code, SIL Open Font License (`licenses/`).
