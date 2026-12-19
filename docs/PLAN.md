# Home Hub – plan

One app to control the TV, the Shelly devices and the Onkyo amplifier, at home and
(through WireGuard) away from home.

Status as of 2026-11-10. Keep this file current; it is the single source of truth.

## Goal and scope

- Control, from one screen: Shelly switches/socket, Onkyo A-9050 (power, volume, mute, input) and the TV (Hisense TV + Android TV stick, ported from `tv-remote` on 2026-11-17).
- Everything local. No dependence on a vendor cloud for control.
- Smallest useful version first. Everything marked *later* stays out until it is actually wanted.

## What we know (verified 2026-11-10)

### Shelly
- 5 physical devices = **6 controllable outputs** (the Shelly app counts channels):
  - 3x Shelly Plus 1PM (Gen2, 1 channel each)
  - 1x Shelly Plus 2PM (Gen2, 2 channels)
  - 1x Shelly Plug S MG3 (Gen3, the socket, reports power)
- Found via mDNS (`_shelly._tcp`) and by probing `/shelly` on the LAN.
- **No authentication enabled** on any of them. Fine behind the router; enable auth before exposing them any other way.
- Local control confirmed end to end by toggling one relay and reading back its state.
- API (Gen2/Gen3, JSON-RPC over HTTP), `<ip>` is the device address:
  - Status: `GET http://<ip>/rpc/Switch.GetStatus?id=0` -> `output`, `apower`, `voltage`
  - Set: `GET http://<ip>/rpc/Switch.Set?id=0&on=true`
  - Toggle: `GET http://<ip>/rpc/Switch.Toggle?id=0`
  - Device info: `GET http://<ip>/rpc/Shelly.GetDeviceInfo`
  - The 2PM uses `id=0` and `id=1` for its two channels.

### Onkyo A-9050
- Integrated amplifier, **no network control**. Controllable by IR (remote), maybe also the wired RI port (not investigated, not needed for now).
- IR is one-way: we can send commands but cannot read volume/input/power state back.
- Onkyo codes are NEC, device id `03`/`04` (not the usual `6D`). Volume, mute and power (toggle) confirmed 2026-11-11; inputs still to be captured from the real remote.

### Hisense TV (VIDAA) – from the `tv-remote` project notes (AGENTS.md)
- Already handled over the network by `tv-remote`: volume/mute with level readback (UPnP) and power on (Wake-on-LAN).
- **Superseded 2026-12-12:** the TV's own remote protocol does work with a certificate the user imports; the TV page
  uses it now ("TV page over the network" below). What follows is the state before that.
- **Not possible over the network (as believed then):** power off and input switching. VIDAA's own remote protocol needs a Hisense-issued client certificate, and a phone as Bluetooth remote was tried and dropped. The notes conclude these need a Wi-Fi IR bridge, which is what the ATOM Lite is.
- So the IR bridge also carries the TV's *power off*, *input* (and any other key) buttons. Volume and power on stay with UPnP / Wake-on-LAN.
- **Remote (model 58A6FG, voice remote):** phone-camera test on 2026-11-10: the **Onkyo remote shows an IR flash** (so the camera can see IR and the amp is capturable), the **Hisense remote shows nothing**, so it is most likely Bluetooth/RF only. The remote's `ERF…` code (inside the battery compartment) is not yet known.
- **The TV accepts IR** (verified 2026-11-14): VIDAA database codes (NEC `00 BF`) for power, source, arrows, OK, back and mute work through the bridge (docs/PROTOCOLS.md). So power off and input switching go over IR, the rest over the network.
- One bridge may cover both TV and amp if they are side by side and the LED beam reaches both; otherwise a second bridge or an external LED.

### Remote access
- WireGuard on the FRITZ!Box is already set up, so the app just uses the same LAN addresses when away.

## Architecture

```
            Phone / app
                 |
     LAN (or WireGuard when away)
   +-------------+---------------+
   |             |               |
 Shelly x5    IR bridge       Android TV
 (HTTP RPC)   (ESPHome,       (existing
              HTTP)           tv-remote
                 |            protocol)
              IR LED
                 |
              Onkyo A-9050
```

- **IR bridge** = M5Stack ATOM Lite (ESP32) running ESPHome. An M5Stack Unit IR on the Grove port sends the Onkyo codes with its LED (it can sit right at the amp's IR window on a Grove cable) and captures codes from original remotes with its receiver. The ATOM's built-in LED is not used (too weak).
- App talks to every backend through one small interface per device kind (`turnOn`, `turnOff`, `press(button)`), so a new device type is one new module and nothing else changes.

## App layout (decided 2026-11-10)

From a wireframe round (variants: one long list, tabs, tiles + amp bar, menu first). Chosen: **menu first**.

- **Start screen = menu** with one large entry per section (Switches, Amplifier, TV, Android TV, HDMI Switch and custom pages), each with a short
  status line ("1 of 6 on · 7.6 W"). More sections later are more entries. Settings behind a key in the menu's header.
- **Each section opens full screen.** No tab bar: the TV remote needs all the vertical space.
- **Back to the menu: the system back only, the same on every page** (Android back button / back gesture, iOS
  left-edge swipe). No header, no back button, no extra row anywhere, so every page keeps its full height and width.
  A one-time hint explains it the first time a section opens.
  - Rejected: a header (costs height the TV remote needs), a menu icon in a page's own top row (no horizontal room on
    the TV remote, and different per page), a pull-down from the top (notification shade / Control Center), a custom
    sideways swipe (the remote's pager), a bottom grab handle (the user's swipe-up gesture starts there).
  - **To evaluate in daily use:** the user is usually not a fan of gesture-only navigation. If it does not work out,
    add the fallback: **a small back button at the top left, on every page** (same place and look everywhere).
    **Added 2026-11-17 (the user's call):** a small back key at the start of every page header below the menu
    (`LocalBack`, `BackKey`), also in the Android TV header where its settings key was. The system back still works. It sits
    in each page's own top row rather than a separate header; on the TV page that means making room in the remote's
    top row.
  - Watch while building: the remote's pager swipe must not trigger the back gesture; on iOS the edge swipe can stop
    working when the navigation bar is hidden (known SwiftUI pitfall, needs the usual fix).
- **The app reopens on the last page used**, not always on the menu.
- **The menu is the user's** (2026-11-10): the sections can be renamed (the name is also the page title) and
  reordered by drag, since 2026-11-17 with the menu's own "Edit" key (it was Settings → Menu). A preference (shared on request, docs/SHARING.md).
- **Settings has a visible back button** (top left, "‹") as well as the system back: it is not a full-height
  control page, so the button costs nothing. Since 2026-11-17 every page has a small back key (above).
- **Switches page:** one row per output (name, watts, timer), On/Off button on the right; tapping the name opens a
  sheet with rename + auto-off/auto-on. Or "Grid" (2026-11-17): compact cards of equal height, two to a row.
- **Amp page:** will grow (more keys than power/volume/mute/inputs); built like the TV remote, with a pager if the
  keys stop fitting.
- Look and feel (colours, fonts, styles) comes after the first slice, before the iOS port. The first slice used plain
  Material 3 with every colour and size taken from one theme file.
- **Design pass (2026-11-17): the look of `tv-remote`, taken over unchanged** (Neon CRT and Glass, its ten palettes,
  its keys, D-pad, dial and rocker), so the TV remote can move in without a redesign. Details: docs/DESIGN.md.

## Hardware

| Item | Status | Notes |
|---|---|---|
| M5Stack ATOM Lite | **running since 2026-11-11** | built-in IR LED (GPIO12, behind the top cover), short range: place it close to the amp, top facing it |
| M5Stack **Unit IR (U002)** (plugs into the Grove port, no soldering) | **running since 2026-11-14** | receiver (captured the amp remote) and a second IR emitter, about as weak as the ATOM's; on a longer Grove cable it can sit right at the amp's IR window. A bare TSOP38238 would also work but needs wiring: power it from 3V3, never 5V |
| Seeed **Grove IR Emitter** (TSAL6200) + Grove cable | **running since 2026-11-24** | replaces the Unit IR as the sender, same pin (GPIO26), no firmware change; narrow beam, several metres: aim it so it reaches the amp and the TV. The first Grove cable was faulty |
| USB-C cable + USB charger | have? | permanent power for the bridge |
| External IR LED + transistor | *later, only if range is bad* | |

## Phases

### Phase 0 – discovery (done)
- [x] Find all Shelly devices on the LAN
- [x] Confirm local control without cloud (toggle + read back)
- [x] Choose the IR approach (ESPHome on ATOM Lite, HTTP)
- [x] Prepare ESPHome config and docs (this repo)

### Phase 1 – IR Bridge (in progress)
- [x] Plug the Unit IR into the Grove port: receiver GPIO32 (white), LED GPIO26 (yellow)
- [x] Install ESPHome, copy `secrets.example.yaml` to `secrets.yaml`, flash over USB
- [x] Reserve fixed IPs in the FRITZ!Box for the bridge and all five Shellys (`*.local` names do not work through WireGuard)
- [x] Candidate Onkyo codes from Flipper-IRDB put into the config (amp keys + test buttons for inputs); compiles
- [x] ESPHome installed on the laptop (`~/.venvs/esphome`), `esphome/secrets.yaml` created with random passwords
- [x] User: join the `dialout` group (USB flashing), fill in the Wi-Fi lines in `secrets.yaml` (2.4 GHz network)
- [x] Flash the ATOM Lite over USB; volume, mute, power work (device id `03`/`04`, found by sweeping all ids); the database inputs do not
- [x] Capture the amp remote: volume matches, input next/previous need NEC repeat codes (now in the config and the app)
- [x] Hisense remote is Bluetooth only (nothing to capture); database VIDAA codes work: power, source, arrows, OK, back, mute (2026-11-14)
- [ ] Fill the real codes into `atom-lite-ir.yaml` (amp and TV buttons), re-flash (over Wi-Fi now)
- [ ] Test each button with `scripts/press.sh`
- [ ] Decide on power handling (see "Open questions")
- [x] Store the bridge login in the Keystore and add "Include passwords" to sharing (docs/SHARING.md)

### Phase 2 – the app (Android first)
- [x] Decide: new separate app, port `tv-remote` features later (decided 2026-11-10)
- [x] Platform: Android (Kotlin, Compose) first; iPhone after the first slice, see "iOS" below
- [x] Project setup: Android skeleton that builds and passes lint, README, AGENTS.md, CLAUDE.md, PROTOCOLS.md
- [x] LAN-only HTTP client (refuses non-private addresses); address check tested with fixtures (a loopback-fake test of the client itself is still open)
- [x] Shelly client: discovery by probing the /24 (found all 5 devices on the real network; mDNS not added, not needed so far), list devices+channels, switch, show power
- [x] Device list storage (names per output, stored on the phone only, no backup)
- [x] Timers per output: show and edit auto-off and auto-on (on/off + delay), written to the device (`Switch.SetConfig`). Two outputs use auto-off today, one for a light after 7 min. Part of the minimum for the Shelly side.
- [x] IR client: amp keys via HTTP with digest login (`IrBridgeClient`); bridge address and login in Settings, "Check" without sending IR
- [x] Menu + Switches + Settings pages (Settings holds devices, IR bridge, sharing); Amp page with power, mute, volume and inputs; "TV (IR)" page with power, mute, the input menu (tv-remote moved into the Android TV page on 2026-11-17); "HDMI Switch" page for the UGREEN switch (1–5, Next; captured 2026-11-17)
- [x] Test through WireGuard from outside (switches and amp, 2026-11-11)
- [ ] First slice done = Shelly outputs (switch, power, timers) and amp buttons work on the real phone

### Phase 2b – organise the switches (requested 2026-11-10)
- [x] Rooms: each output gets a room (pick one already used by another output, or type a new one); Switches page
      has two views, "By room" (headings, outputs without a room under "Other") and "All" (flat, room in the line).
      The view is a personal setting of each phone.
- [x] Icons per output from a small fixed set (ceiling light, lamp, LED strip, socket, fan, heater, TV/media, generic).
      Icons rather than colours: colour is never the only signal, and icons tell outputs apart faster.
- [x] Edit (was "Arrange"): a sort mode with drag handles (outputs within a room, and the rooms; or the flat list in "All"), plus
      Move up/down for accessibility. Rooms without a set order come after the ordered ones; "Other" stays last.
      Output order and room order are household data (shared with 2c); the view choice is personal.

### Phase 2c – share the setup between phones (requested 2026-11-10)
Two people use the app; they share the household setup but keep their own preferences. **Format, rules and the
classification of every setting: `docs/SHARING.md`** (every future setting must be classified there).

- [x] Settings → "Show QR code" (with "Copy link") and "Paste link"; `homehub://import?d=…` opens the app from the
      camera; an import dialog says what changes and nothing is applied before "Import".
- [x] Shared: all settings (2026-11-10, the user's call). Household (devices with address, names, rooms, icons,
      output and room order) always; preferences (list view, look, menu, custom pages) when the receiver ticks the box. Never:
      app state (last page, hints). No credentials yet.
- [ ] "Include passwords" switch, built with the IR bridge (its login): rules in docs/SHARING.md.
- [x] Import: devices matched by id take the shared version; local-only devices stay.
- [x] The sender chooses the parts too (checkboxes in the share dialog; 2026-11-10, the user's call).
- [x] `SettingKeys` classifies every stored key (household / preference / state); `ShareTest` fails for an unclassified one.
- [ ] Check on the second phone: scan with its camera app (does that camera open `homehub://` links?) and import.
- It is a copy, not a sync (see SHARING.md).

### Android TV page – tv-remote ported (2026-11-17)

The user's call: port everything, leave `tv-remote` itself as it is. Its code moved into `tv/` nearly unchanged
(package, Home Hub's theme, LAN checks, its own appearance settings and launcher icons dropped in favour of Home Hub's).

- [x] Protocol, pairing, connection, TV state, voice, app shortcuts, UPnP volume, Wake-on-LAN, keep-awake, theater mode
- [x] The TV page: find and pair when no TV is paired, the remote; its settings (first behind its gear key) are in Settings > Remote, TV and Android TV since 2026-11-17
- [x] Pair the stick from Home Hub on the real phone (each app has its own pairing; tv-remote keeps its own), 2026-11-17
- [x] TV for volume and Wake-on-LAN set up (copied from tv-remote's settings); Wake-on-LAN moved to the TV (IR) page
- [x] Android TV blocks for custom pages (app row, D-pad, keys, volume, number pad, more keys), 2026-11-17
- [x] Actions: one key on a custom page runs the user's steps (stick on/off, Wake-on-LAN, IR keys, switches, waits), 2026-11-18 (docs/DESIGN.md)
- [ ] Try an "all on" action on the real devices (stick, TV, amp)
- [x] TV settings shared between phones (2026-11-17): the TV for volume as household, remote behaviour and app shortcuts as preferences; the pairing stays per phone (docs/SHARING.md)

### TV page over the network – the TV's own remote protocol (2026-12-12)

A probe outside this repo showed that the Hisense TV's own protocol (VIDAA: MQTT over TLS, port 36669) works on the
real TV: pairing with a PIN, keys, power off and on from quick-start standby, direct input switching by the TV's own
ids, volume, and the TV reports every change. So the TV page stopped using the IR Bridge (docs/PROTOCOLS.md, "Hisense
TV"; docs/DESIGN.md).

Decided (the user's call): **Hisense's client certificate is imported in the app** from the user's own PEM file
(Settings > TV), stored encrypted, never in the repo or the builds. Wake-on-LAN stays, for deep standby.

- [x] Core in both apps, against `spec/fixtures/vidaa.json`: login derivation (checked against `vidaa-control` 1.1.0),
      MQTT packets, the TV's state, tokens, PEM import
- [x] Android: client (TLS with the imported certificate, the TV pinned), TV page (power, D-pad, Home, Menu, Back,
      Exit, Mute, volume with the reported level, Wake, Input; a swipe to the inputs by their names on the TV), pairing
      on the page, certificate and pairing in Settings > TV, the TV's custom-page blocks; session tested against a
      loopback fake
- [x] The Android TV page's volume and mute over the TV's own protocol once it is paired (UPnP made the TV ask on
      screen every time); the TV page's pager dots plain
- [x] A key at the bottom of each of the two pages straight to the other ("TV" / "ATV"); the TV page's header like
      the Android TV page's (link icon, what is on screen as a chip)
- [x] Action steps over the TV's protocol: TV on (falls back to Wake-on-LAN), TV off, TV input by name, mute, input
      menu, home; the TV's IR keys left the editor
- [x] On the real TV from the Android phone (2026-12-12): import, pairing, keys
- [x] iOS: the same, written without a Mac (demo mode: `-demoHisense remote|standby|pairing|setup`,
      `-demoHisensePage 0|1`)
- [x] iOS: first CI run of the new code: build, tests and screenshots pass (2026-12-12)
- [x] Real TV, Android: no more prompt on the TV from the Android TV page's volume keys (the user, 2026-12-12)
- [ ] Real TV, Android: token after 7 days (refresh)
- [ ] Real TV: does it accept the phone's own client id? (The app falls back to the TV's MAC as the id, which the probe
      used; docs/PROTOCOLS.md.) Two phones connected at once?
- [ ] Real TV, iPhone: the same checks
- *Later, only when wanted:* the TV's apps, a "TV · inputs" block for custom pages, reading the Wake-on-LAN MAC from the TV's description (`macWifi`), removing the TV's IR buttons from
  the bridge.

### iOS (after the first slice)
Decision 2026-11-10: **Android first, iPhone after the first slice**, not both at once. Reasons: the model is still
moving, so two codebases would double every change; iOS can only be built and tested through GitHub Actions (no Mac),
so each iOS iteration is a CI round trip; porting a settled design is cheaper (`tv-remote` went the same way). To keep
the port cheap: a pure core layer, everything written down in `docs/PROTOCOLS.md`, and shared test fixtures in
`spec/fixtures/` that both platforms run. Setup then follows `tv-remote` (Swift package core, XcodeGen, macOS CI).

Updated 2026-11-10: **iOS starts after the design pass**, not right after the first slice (the user's call): the look
should be settled first so it is built once. The second user has an iPhone 13 mini, so sharing the setup (2c)
only reaches them once the iOS app exists.

- [x] Design pass: tv-remote's look (docs/DESIGN.md), 2026-11-17; one header on every page, Settings as overview + pages,
      HDMI switch as its own page, menu Edit (order, names, new page), custom pages from blocks, app icon (pixel h)
#### The port, step by step (planned 2026-12-10)

Decided with the user on 2026-12-10: full parity (custom pages, editor and actions too); all steps get done, so
their order is only a working order; Home Hub replaces TV Remote on the iPhone; iOS 16 minimum (the iPhone 13 mini
runs current iOS); work on `main`; the iOS workflow runs on changes in `ios/`, `spec/`, the Kotlin core and the Kotlin files the Swift
data is generated from.

Two native apps in this repo (`android/`, `ios/`), no Kotlin Multiplatform: the Android core works, the UI would be
written twice either way, and there is no Mac to debug a shared build. What keeps the two apps the same is the
contract: `docs/PROTOCOLS.md`, `docs/SHARING.md` and `spec/fixtures/`. Rules for working on both: AGENTS.md,
"Android and iOS".

**Step 0 – get Android ready to be copied**
- [ ] Close the open Android checks: the "all on" action on the real devices, the emitter's position (amp and TV
      from one spot)
- [x] Fixtures for what has none: a page with an action in `setup-share.json`, the IR key list (`ir-keys.json`, also
      checked against the firmware's button names), running an action (`action-run.json`); the palettes are generated
      for Swift instead (`tools/port_data_to_swift.py`)
- [x] Move the step logic of an action (order, waits, what a failed step does) out of `HomeViewModel` into `core/`,
      with a fixture, so iOS does not copy it by reading the view model

**Step 1 – skeleton and core** (no iPhone needed)
- [x] `ios/Package.swift` with `HomeHubCore`, mirroring `core/` file by file; `swift test` runs every file in
      `spec/fixtures/` on Linux (2026-12-10)
- [x] The tripwire: `SettingKey.kind` is a switch without a default (an unclassified key does not compile) and
      both apps check their classes against `spec/fixtures/setting-keys.json`
- [x] `tools/port_data_to_swift.py`: palettes, glyphs, output icons, app logos and the app catalogue generated from the
      Kotlin sources; `--check` in CI and in the core tests. The IR keys are checked against `ir-keys.json` instead
- [x] `ios/project.yml` (XcodeGen, iOS 16+), `.github/workflows/ios.yml` on a macOS runner: core tests, app and UI
      tests on an iPhone 13 mini simulator, screenshots of every screen, unsigned IPA
- [x] Demo mode (made-up devices, no network) for the screenshots and UI tests
- [ ] Install the first IPA on the iPhone 13 mini with AltStore and refresh it once (AltStore was never tried)
      (installed 2026-12-12 and running; the weekly refresh is still to be seen)
- [x] iOS port of what Android got on 2026-12-12 after pairing the iPhone made the stick forget the Android phone:
      `pairingClientName` (core, `spec/fixtures/pairing-name.json`) and a certificate named after itself
      (`Identity.swift`; an old "tvremote" one is replaced once, when a pairing starts), the "Pair again" link state,
      and no back-off reset for connections the stick closes unanswered (docs/PROTOCOLS.md, "Two phones on one stick").
      Installing this build changes nothing on its own: the iPhone's current pairing keeps working until the user pairs
      again.
- [ ] A Hisense TV without a UPnP renderer (the new one, 2026-12-18): "Choose the TV" finds it by its remote port, in
      both apps (docs/PROTOCOLS.md). Paired and working on the Android phone (the user, 2026-12-18); the iPhone needs
      a build with it, together with the amplifier volume choice and the new key order (same date, PROTOCOLS.md).
- [ ] The build with that port on the iPhone (AltStore "+" over the old one, same Apple ID: the data stays), then see
      with the real stick that both phones stay paired and that "Pair again" shows when it should (the iOS side of the
      stick's refusal is a guess: a TLS 1.3 stick closes after the handshake, which is what the check looks for).

**Step 2 – first slice on the iPhone**
- [x] The LAN-only HTTP client (same address check, same fixtures; HTTP/1.1 over Network.framework to the checked
      address), Keychain for credentials, storage through `SettingKey`
- [x] Menu, Switches (rooms, icons, timers, edit mode), Settings with Devices and Look
- [x] Import the setup link (Camera app via `homehub://`, and "Paste link")
- [ ] Install on the iPhone 13 mini and switch a real output

**Step 3 – IR and TV**
- [x] IR Bridge client (digest login, tested against a fake bridge), the Amplifier, TV (IR) and HDMI Switch pages
      (the TV page left IR on 2026-12-12, above)
- [x] The Android TV page: tv-remote's Swift core and `Platform/` copied, with Home Hub's changes (LAN check on every
      socket, connected only while a remote page shows, actions, shared settings)
- [x] Find devices by probing the /24; Wake-on-LAN also to the TV's own address (no multicast entitlement)

**Step 4 – the rest**
- [x] Custom pages, blocks, sections, actions, menu Edit
- [x] Share from the iPhone (QR code, "Copy link"), "Include passwords"
- [x] App icon per palette (the user picks it in Settings > Look: iOS shows an alert on every change)
- [x] `docs/iPhone-Installation.md`, adapted from tv-remote's

**Verified in CI (2026-12-10):** the Swift core against every fixture, the LAN-only client, the bridge's digest login,
the TV's TLS, pairing and control connection against loopback fakes, storage and the Keychain, and on an iPhone 13 mini
simulator in demo mode: keys, a swipe that starts on a key, an action's steps in order, switching an output; screenshots
of every screen. The unsigned IPA builds.

**Still to check on the real iPhone** (CI only proves the simulator with made-up devices): the local-network prompt,
switching a real output, the IR Bridge login, pairing the stick and its keys, the TV's volume, Wake-on-LAN, the
voice search, importing the Android phone's QR code with the Camera app, the app icon change, keep-awake and theater.

#### Releases and installing

- **Android:** the debug APK over adb, as now. Android signs it with the laptop's automatic debug key
  (`~/.android/debug.keystore`): an update must carry the same key, so keep a backup of that file. Without it (new
  laptop) the app has to be uninstalled first, which deletes its settings and pairing (the setup comes back by
  importing a share link).
- [ ] Later (the user's call, 2026-12-10, not urgent): a release build signed with Home Hub's own key, the key backed
      up outside the laptop, so a lost debug key never costs the settings.
- **iPhone:** the unsigned IPA from CI on the same release, installed with AltStore and a free Apple ID. The app
  expires after 7 days unless AltStore refreshes it over Wi-Fi from a computer running AltServer (a MacBook or a Windows PC,
  also ARM; docs/iPhone-Installation.md); settings and the pairing survive.
  If the weekly refresh turns out to be annoying: a paid Apple developer account (TestFlight builds last 90 days,
  no computer, and the multicast entitlement becomes possible).
- **Releases:** the IPA is attached to a GitHub release; one version number for both apps; a tag only when the user
  asks. v0.1.0 (2026-12-10): a draft release with the first iPhone IPA, to be published once it works on the iPhone.
  v0.2.0 (2026-12-12): the TV page over the network, the Look options, status lines in the menu; also a draft with the IPA.
  v0.2.1 (2026-12-12): two phones on one Android TV stick (a name of its own per phone, "Pair again"), plain pager dots
  on the iPhone; also a draft with the IPA.
  v0.2.2 (2026-12-18): a Hisense TV without a UPnP renderer, the volume keys on the amplifier, the Android TV page's
  key order. Published on 2026-12-18 with the tag `v0.2.2` (the user's decision: 0.2.0 had been running on the iPhone
  since 2026-12-12); the drafts of 0.2.0 and 0.2.1 were deleted, the 0.1.0 draft stays.
  v0.2.3 (2026-12-19): the TV's inputs in port order, holding OK on the Android TV page as a long press.
  Published on 2026-12-19 with the tag `v0.2.3` and the IPA.

### Later (only when wanted)
- Time schedules: none in use (checked 2026-11-10). If wanted, they run on the device (`Schedule.*`), no server needed
- Enable authentication on the Shelly devices and send credentials from the app
- Detect whether the amp is on, by plugging it into the Plug S MG3 and reading its power draw
- More IR devices (soundbar, fan, ...): just more buttons on the same bridge; one bridge per room
- RF 433 MHz devices: separate RF module or an ESP32 variant with RF

## Open questions

1. ~~Where does the app live?~~ **Decided 2026-11-10: a new, separate app.** The `tv-remote` features get ported into it later; until then `tv-remote` stays as is.
2. **Amp power state.** If the remote has a single power-toggle button, "on" and "off" are the same code and the app can fall out of sync. Options: separate on/off codes if the remote has them, or the Plug S MG3 power reading above.
3. **Which inputs does the remote have?** Decide the input buttons after seeing the remote.
4. **Names of the six Shelly outputs.** Needed before the UI.

## Risks and notes

- **IR range.** The ATOM Lite LED is a single weak LED: in the first test it only worked from close up. Place it near the amp's IR window, top facing it; the Unit IR's LED is about as weak. 40 mA pin drive did not help. Since 2026-11-24 the Seeed Grove IR Emitter sends instead; still to check: amp and TV both react from one spot.
- **IR is one-way.** No state feedback from the amp.
- **Plain HTTP.** The bridge and Shelly traffic is unencrypted. Acceptable on the LAN and inside WireGuard. Do not expose either to the internet directly.
- **Fixed addresses.** Use DHCP reservations in the FRITZ!Box (or mDNS names) so the app does not break when addresses change.
- **ESPHome URL scheme and login.** In ESPHome 2026.10 the web server addresses entities by *name* (`/button/Amp%20Volume%20Up/press`). Renaming a button changes its URL. If ESPHome is upgraded much later, re-check this. The web login uses HTTP digest authentication (set explicitly), implemented in `core/Digest.kt` (MD5 and SHA-256, so Shelly authentication can use it too).
- **mDNS does not cross the VPN.** Away from home, `*.local` names and discovery do not work. The app stores each device's address (found at home) and uses that; give every Shelly and the bridge a fixed address in the FRITZ!Box. Discovery is a home-only action.
- **No private data in this repo.** No real IP addresses, Wi-Fi names, passwords or device IDs. Secrets live in `esphome/secrets.yaml` (git-ignored). `scripts/press.sh` reads credentials from environment variables.
