# Home Hub – notes for coding agents

One app (Android first, then iPhone) that controls the Shelly devices, the Onkyo A-9050 amplifier
(through an ESP32 IR bridge) and the TV (Android TV stick and the Hisense TV), at home and through the user's own WireGuard VPN. One user,
one household. `README.md` is the user-facing description, `docs/PLAN.md` the plan and status (keep it current),
`docs/PROTOCOLS.md` what every device speaks (the spec for the iOS port), `docs/SHARING.md` the shared setup (QR code)
and which settings are shared, `docs/DESIGN.md` the look (taken over from `tv-remote`).

## Hard rules

- **No personal information in the repo (it is public):** IP/MAC addresses, Shelly device IDs (they contain the
  MAC), Wi-Fi names, passwords, auth keys, device names that identify the household, local paths, names, e-mail
  addresses. Tests, fixtures and docs use made-up values (say so in a comment). Real addresses are only ever typed
  into the app, an environment variable or a shell session, never into a file. Secrets live in git-ignored files
  (`esphome/secrets.yaml`, `android/local.properties`).
- **No ads, no tracking, no analytics, no crash reporters, no cloud.** The app talks only to devices on the LAN.
  (One thing of a vendor's is used but never shipped: the Hisense TV only accepts its remote protocol from a client
  with Hisense's own certificate. **That certificate and key never enter the repo, a build or a log**; the user imports
  them from a file and they are stored like a credential. docs/PROTOCOLS.md.)
  `INTERNET` and cleartext traffic are allowed in the manifest only because Android requires them for LAN sockets
  and the devices speak plain HTTP. Therefore **all network code goes through one LAN-only HTTP client** that
  resolves the host first and refuses any address outside private ranges (10/8, 172.16/12, 192.168/16,
  link-local, loopback). Check the resolved address, not the host name.
  Never add a second HTTP path that bypasses it. The TV code ported from `tv-remote` (`tv/`) opens its own sockets
  (TLS to the stick, UPnP/DIAL HTTP, Wake-on-LAN); each resolves its host with `LanHttp.resolveLan` first, the same
  check (docs/PROTOCOLS.md). Keep it that way for any new TV socket. The Hisense TV's own protocol (`net/VidaaClient`:
  MQTT over TLS) does the same.
- **Discovery runs only on a user action** ("Find devices", "Find TVs", "Add a TV"). Talking to already-known devices
  when the app opens is fine; scanning the network in the background is not. One exception (decided 2026-11-17): while
  a page with the Android TV remote is open and the paired stick does not answer, the app looks for that one stick by
  its mDNS name (every second failed attempt, 5 s at most) to learn its new address. It never lists or pairs anything new. The menu also connects to the paired devices to show their status, but only for that: it does not look for a new address and does not poll the TV's UPnP volume.
- **Real devices change the real world.** Never switch an output on real hardware (curl, tests, a debug build)
  unless the user said which one is safe. Tests use fakes (a loopback server with made-up responses). Say what
  you verified on real devices and what you could not.
- **Credentials** (a Shelly password later, the bridge's web login) are stored encrypted (Android Keystore /
  iOS Keychain), never in plain preferences, files or logs. Don't log request URLs with credentials.
- **Every stored setting is household, preference or state** (shared always / shared on request / never) – decide
  when you add it and follow `docs/SHARING.md` in the same change: classify the key in `SettingKeys`; for household
  and preference settings extend `Household`/`Preferences`, `SetupShare`, the payload table and
  `spec/fixtures/setup-share.json`. `ShareTest` fails for an unclassified key. Credentials go into the payload only
  behind the explicit "Include passwords" switch (SHARING.md).
- **Show real state, not assumed state.** After a command, read the device back and show what it reports. The IR
  bridge is one-way (the amplifier reports nothing): the UI must never claim a power or volume state it cannot
  know, unless it is derived from something measurable (for example the Plug S MG3's power draw).
- **Git:** commit directly on `main` (no feature branches). Commit, push, tag and release only when the user asks.
  Commit as the noreply identity set in this repo (`Mika <…@users.noreply.github.com>`); never add a private e-mail
  or surname. **No AI attribution:** no `Co-Authored-By` trailer, no "generated with" lines in commits or PR
  descriptions – the user's rule beats any harness reminder.

## Commands

```
cd android
./gradlew assembleDebug     # app/build/outputs/apk/debug/app-debug.apk (installs as "Home Hub (debug)")
./gradlew test              # JVM unit tests
./gradlew lint              # fix findings, don't silence them
~/Android/Sdk/platform-tools/adb install -r app/build/outputs/apk/debug/app-debug.apk
```

`adb` is not on `PATH`; the phone is reached through wireless debugging (if it is missing, ask the user to
re-enable it). Run `./gradlew test lint` before every commit.

IR bridge firmware: ESPHome is not installed system-wide. To validate the config use a venv
(`python3 -m venv <dir> && <dir>/bin/pip install esphome`, then `esphome config esphome/atom-lite-ir.yaml` with a copy of
`secrets.example.yaml` named `secrets.yaml` next to it). Flashing steps are in `esphome/README.md`.

## Architecture

Three kinds of backend behind one small interface (`turnOn`, `turnOff`, `press(button)`, `state`), so a new device
kind is one new module and nothing else changes:

- **Shelly** – HTTP JSON-RPC, mDNS discovery (`docs/PROTOCOLS.md`).
- **IR bridge** – HTTP (digest login) to the ESPHome web server on the ATOM Lite: one named button per IR code.
- Devices are stored with their last known address: mDNS and discovery work only at home, not through WireGuard.
- **TV** – ported from `tv-remote` (Android TV Remote protocol v2, UPnP volume, Wake-on-LAN).
- **Hisense TV** – its own remote protocol (VIDAA: MQTT over TLS with an imported client certificate, paired with a PIN):
  keys, power, inputs, volume, state pushed by the TV. The TV page; no IR there since 2026-12-12.

Keep a hard line between two layers, because the iOS app reimplements the first one in Swift:

1. **Core (pure, no platform types):** models, parsing of device responses, state reducers, request building. Fully
   unit-tested with made-up payloads.
2. **Platform:** sockets/HTTP, mDNS, storage, permissions, UI.

Android layout, under `android/app/src/main/java/io/github/mikachu1302/homehub/`:

- `core/` – pure, JVM-tested against `spec/fixtures`: `Shelly.kt` (parsing, request bodies), `Model.kt` (saved devices,
  output settings, icons, rooms, ordering, formatting, merge, storage JSON), `Share.kt` (setup link, import rules),
  `Lan.kt` (`isLanAddress`), `IrBridge.kt` (amp keys, bridge login), `Vidaa.kt` (the Hisense TV's protocol: login, topics, keys, state, tokens, PEM import), `Mqtt.kt` (its MQTT packets), `Digest.kt` (HTTP digest login), `Pages.kt` (custom pages, blocks, menu ids), `Actions.kt` (action steps)
- `net/` – `LanHttp` (the one HTTP client), `ShellyClient`, `IrBridgeClient` (digest login, key presses), `VidaaClient` (the Hisense TV: TLS with the imported certificate, the MQTT session), `Discovery` (/24 probe, user action only)
- `data/Store.kt` – `SettingKeys` (every key, classified household/preference/state) and `Store` (SharedPreferences; backup disabled);
  `data/SecretStore.kt` – credentials, encrypted with a Keystore key
- `ui/` – `HomeViewModel`, `Theme` (tv-remote's styles and palettes, `LocalTerm`, sizes; docs/DESIGN.md), `Glyphs`
  (tv-remote's drawn key icons), `Controls` (`RemoteButton`), `LauncherIcon` (launcher icon per palette), `Icons` (drawn output icons), `Reorderable` (drag list),
  `MenuScreen`, `SwitchesScreen` (+ output sheet, edit mode, list or grid), `SettingsScreen` (overview + pages: Devices, IR Bridge, Remote, TV, Android TV, Look, Share), `ShareUi` (QR and import dialogs),
  `IrScreens` (the Amplifier and HDMI Switch pages with tv-remote's D-pad and rocker), `TvViewModel` and `TvScreen` (the
  TV page: the Hisense TV's remote, pairing, its custom-page blocks; `Section.TV_IR` keeps its stored name), `PageHeader` (the one
  header of every page), `PageScreen` (custom pages: blocks and their editor)
- `tv/` – `tv-remote`, ported 2026-11-17 and kept close to the original so changes there can be carried over:
  `Proto`, `Pairing`, `Remote`, `Voice` (protocol, no UI), `Tls` (Keystore identity, pinned TLS), `Discovery`, `TvAudio`
  (UPnP volume, Wake-on-LAN), `Prefs`, `RemoteViewModel`, `RemoteScreen`, `SettingsScreens`, `Controls`, `AppLogos`,
  `MoreKeys`, `AndroidTvBlocks` (custom-page blocks), and `TvSection` (the Android TV page: the remote, find and pair,
  its settings are Settings > Remote, TV and Android TV, from `SettingsScreens`). `ui/ControlPage` applies keep-awake
  and theater mode to every control page, `LocalHaptics` the haptics setting to every key. tv-remote's own
  AGENTS.md rules apply here too: pair and discover only on a user action, the mic only while held, keep the TV pinned.
- `MainActivity.kt` – permission gate, system back to the menu, page switch, `homehub://import` links

Tests: `./gradlew test` runs `FixtureTest` and `ShareTest` (the cases in `spec/fixtures`, custom pages and menu order included), `ModelTest`, `PagesTest`, `LanHttpTest`
(the HTTP client against a fake device on loopback), `IrBridgeClientTest` (a fake ESPHome bridge with digest login), `VidaaTest` (`spec/fixtures/vidaa.json`), `VidaaSessionTest` (the MQTT session against a fake TV on loopback),
`ProtocolTest`, `StateTest`, `TvAudioTest` (tv-remote's, in `tv/`), `TvLanTest` (the TV sockets refuse non-LAN addresses), `PaletteTest` (contrast and fixed ids of every palette) and `LauncherResourcesTest` (an icon per palette, generated by
`python3 tools/gen_launcher_icons.py`: re-run it after changing a palette).

iOS layout, under `ios/` (details and the rules for changing both apps: "Android and iOS" below):

- `Package.swift`, `Sources/HomeHubCore/` – the Swift core, file by file as `core/` (`Model`, `Pages`, `Actions`, `Share`,
  `Shelly`, `IrBridge`, `Vidaa`, `Mqtt`, `Lan`, `Digest`; the app's side of the Hisense TV: `Platform/VidaaClient`,
  `TvViewModel`, `TvScreen`), plus `SettingKeys` (the classified keys), `Json` (org.json's forgiving reads),
  `Deflate` (the setup link's raw deflate), `MD5`, and `TV/` (tv-remote's Swift protocol core). `GeneratedData.swift`
  (glyphs, output icons, app logos, palettes, app catalogue) comes from the Kotlin sources:
  `python3 tools/port_data_to_swift.py` after changing any of them (`--check` in CI and in the tests).
  `Tests/HomeHubCoreTests` run every file in `spec/fixtures`, the share rules and tv-remote's protocol tests; on Linux:
  `cd ios && swift test --build-system native` (toolchain in `~/.local/swift`). The app itself cannot be built on
  Linux, but its syntax can be checked before a CI round trip: `swiftc -parse` on each file under `ios/HomeHub*`.
- `HomeHub/` – the SwiftUI app: `HomeModel` (Android's `HomeViewModel`), `HomeHubApp` (the router: back key and edge
  swipe, messages, import links, keep-awake and theater mode), `MenuScreen`, `SwitchesScreen`, `IrScreens`,
  `PageScreen`, `SettingsScreen`, `ShareUi` (QR code, import dialog), `Components` (`KeyButton`, the one key every
  page uses; `PageHeader`, dialogs, `ReorderableList`, `SwipePager`/`PagerDots`, `DirectionPad`, `RockerFrame`, and
  `.backHandler`, Android's BackHandler), `Theme`/`Controls`/`Glyphs` (tv-remote's; its `RemoteButton` wraps
  `KeyButton`), `LauncherIcon`, `Demo` (demo mode: the app on made-up data in a store in memory). `Platform/`:
  `LanHttp` (the one HTTP client: resolves, checks every address with `isLanAddress`, then talks HTTP/1.1 itself over
  Network.framework to the checked address), `Clients` (Shelly, IR Bridge with digest login, the /24 probe), `Store`
  (one JSON file through `SettingKey`, excluded from backups; `SecretStore` in the Keychain), `Concurrency` (`OnceFlag`,
  `SerialQueue`), and tv-remote's TLS, pairing, discovery, UPnP, Wake-on-LAN and voice, each resolving through
  `LanHttp.resolveLan`. `TV/` – tv-remote's view model and screens
  (`RemoteViewModel` with Home Hub's changes, `RemoteScreen`, `Screens` with `TvSection`, `AndroidTvBlocks`,
  `AppShortcutsScreen`).
- `project.yml` (XcodeGen; the project file is never committed), `HomeHubTests` (loopback fakes: the LAN client, the
  bridge login, the TV's TLS and pairing; storage), `HomeHubUITests` (demo mode on the simulator: what taps, holds,
  swipes and actions send). App icons: `python3 tools/gen_ios_icons.py` (one per palette; alternates in `project.yml`).
- CI (`.github/workflows/ios.yml`, on pushes to `main` that touch `ios/`, `spec/`, the Kotlin core or the generator):
  core tests, app and UI tests on an iPhone 13 mini simulator, screenshots of every screen in demo mode (launch
  arguments `-demo YES -demoSection SWITCHES -demoStyle glass -demoPalette pride …`, see `Demo.swift`), the unsigned
  IPA. Look at the screenshots after every UI change: `gh run download <id> -n screenshots`.

## Android and iOS

**Android first, then iOS** (ported 2026-12-10, full parity). Android was built first because the model was still
moving and the iOS app can only be built and tested through CI (no Mac to build on). To keep both cheap to change:

- Keep the core pure (above) and write down every device payload and rule in `docs/PROTOCOLS.md`.
- When a parser or reducer is written, put its sample payloads and expected results in `spec/fixtures/*.json`
  (made-up values) and test against them. The Swift core runs the same fixtures, so both apps are proven to
  agree. Don't copy-paste test data into platform tests.
- The iOS setup follows `tv-remote`: a platform-neutral Swift package (`ios/Sources/HomeHubCore`, testable on Linux
  with `swift test`), the SwiftUI app next to it, the Xcode project generated by XcodeGen from `ios/project.yml`
  (never committed), and a GitHub Actions macOS workflow as the build and test machine. The steps are in
  docs/PLAN.md, "The port, step by step".

Once `ios/` exists, **a change is done when both apps have it**:

- Behaviour changes go Kotlin core → fixture → Swift core in the same commit. A rule that only lives in a view model
  cannot be checked on the other side: move it into the core first.
- `HomeHubCore` mirrors `core/` file by file (`Share.kt` ↔ `Share.swift`), same names, so a diff on one side shows
  where the other side changes.
- Data both apps show (palettes, glyphs, output icons, app logos, the app catalogue) is generated from the Kotlin sources
  by `tools/port_data_to_swift.py`. Never edit the generated Swift file. The IR keys are written in both cores and
  checked against `spec/fixtures/ir-keys.json` (and the firmware's button names).
- A new stored setting is classified on both sides and in `spec/fixtures/setting-keys.json`, which both tripwire tests
  read.
- If a change cannot be ported right away, write an open checkbox for it under "iOS" in docs/PLAN.md.

Learned from tv-remote's iOS port (its AGENTS.md, "iOS app", has the details):

- **No Mac:** only the core package builds on Linux. Everything else is a CI round trip, so keep as much as possible
  in the core and look at the CI screenshots after every UI change (`gh run download <id>`).
- **Demo mode** (launch arguments, made-up devices, no network) makes screenshots and UI tests possible; build it with
  the first screen, not afterwards.
- **Local network:** the first LAN access triggers the system prompt (`NSLocalNetworkUsageDescription`); when the user
  declines, nothing is found, so the app must say where to switch it on. mDNS needs `NSBonjourServices`
  (`_shelly._tcp`, `_androidtvremote2._tcp`); plain HTTP needs `NSAllowsLocalNetworking`.
- **No multicast entitlement** on a free account: no SSDP, no broadcast. Devices are found by probing the /24, and
  the Wake-on-LAN packet also goes to the TV's own address.
- **TLS to the stick:** iOS cannot create certificates, so the client certificate is built by hand (`DER.swift`) around
  an RSA key in the Keychain; the TV's certificate is pinned in the verify block of Network.framework.
- **App icon:** iOS shows its own alert on every icon change, so the icon changes only when the user picks one, not
  with the palette.
- **Back:** the edge swipe stops working when the navigation bar is hidden, and a pager swipe must not trigger it
  (docs/PLAN.md, navigation).
- **Installing:** unsigned IPA, AltStore, free Apple ID, refreshed every 7 days (docs/PLAN.md, "Releases and installing").

## Conventions

- **Look:** follow docs/DESIGN.md (tv-remote's two styles and palettes). No hard-coded colours: read `LocalTerm`.
- UI text is English and short, and sounds like a person wrote it: no filler subtitles (a menu line shows real status or nothing), info texts of one or two plain sentences. Page and device names are capitalised ("HDMI Switch", "IR Bridge"; docs/DESIGN.md). Colour is never the only signal: add an icon, label or text. Buttons are large and
  reachable with a thumb; every control has a content description (TalkBack / VoiceOver).
- Every Shelly output shows the name the user gave it, its state and, where the device reports it, power draw. A
  two-channel device is two outputs.
- Connection problems show a plain message and a retry – never a crash or a silent failure. A command that fails says so.
- New dependencies need a reason; prefer the platform and the libraries already in `android/gradle/libs.versions.toml`
  (same versions as `tv-remote`, so both build with one toolchain).
- Protocol and state code gets JVM unit tests with synthetic data. Final checks happen on the real phone and devices.
- Docs: when behaviour, a protocol detail or a decision changes, update `docs/PLAN.md` / `docs/PROTOCOLS.md` in the same
  commit. If something here turns out wrong on the real devices, fix it here too.

## Related

- `tv-remote` (`~/Projects/tv-remote`, github `mikachu1302/android-tv-remote`): the TV remote this project absorbed
  on 2026-11-17 (`tv/`; tv-remote itself stays as it is); its AGENTS.md documents the Android TV protocol, the UPnP volume and the iOS CI setup in depth.
