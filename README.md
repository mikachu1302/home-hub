# Home Hub

One local app (Android and iPhone) for the things in the living room that each have their
own remote or app: Shelly switches and sockets, an Onkyo A-9050 amplifier (through an IR bridge), an HDMI switch and
the TV. Everything stays on your home network; away from home it works through your own VPN.

**Status: Android app in daily use; the iPhone app has every feature and is built and tested by CI, still to be
tried on a real iPhone.** The Android app finds the Shelly devices, switches them, shows
power, edits their auto-off/auto-on timers, groups them by room with icons and your own order, and shares that setup with
another phone by QR code ([docs/SHARING.md](docs/SHARING.md)). It drives the amplifier, the TV and the HDMI switch over
IR, includes the TV remote from [tv-remote](https://github.com/mikachu1302/android-tv-remote) (Android TV stick, TV
volume, Wake-on-LAN), and lets you build your own pages from blocks. See [docs/PLAN.md](docs/PLAN.md).

## Goals

- One screen for Shelly outputs (switch, power draw), the amplifier (power, volume, mute, input) and the TV.
- No cloud, no accounts, no ads, no tracking. The app talks only to devices on your LAN.
- Small and tidy: the smallest version that is useful first, then grow it.

## What controls what

| Device | How the app reaches it |
|---|---|
| Shelly Plus / Plug (Gen2, Gen3) | plain HTTP JSON-RPC on the LAN, found with mDNS |
| Onkyo A-9050 (IR only) | HTTP to a small ESP32 IR bridge (M5Stack ATOM Lite running ESPHome, with a Seeed Grove IR Emitter), which sends the infrared codes |
| Android TV stick (waipu.tv 4K) | Android TV Remote protocol v2 over TLS, paired once (from tv-remote) |
| Hisense TV | its own remote protocol (MQTT over TLS, paired once with a PIN; needs Hisense's client certificate, which you import yourself): power, inputs by name, navigation, volume. Power on from deep standby by Wake-on-LAN; volume from the Android TV page over UPnP |
| UGREEN HDMI switch | the IR bridge |

Details of every protocol: [docs/PROTOCOLS.md](docs/PROTOCOLS.md).

## Repository layout

```
android/    Android app (Kotlin, Jetpack Compose)
ios/        iPhone app (SwiftUI) and HomeHubCore, its Swift core (runs the same fixtures), see AGENTS.md
esphome/    firmware config + setup guide for the IR bridge
scripts/    small helpers for testing the bridge from a shell
tools/      gen_launcher_icons.py / gen_ios_icons.py (app icons per palette), port_data_to_swift.py (data tables
            for the iPhone app, generated from the Android sources)
spec/       fixtures/: shared test data, run by the Android and the iPhone core
docs/       PLAN.md (status and plan), PROTOCOLS.md (what we talk to), SHARING.md (the shared setup),
            DESIGN.md (the look)
licenses/   font licences
AGENTS.md   rules and conventions for contributors and coding agents
```

## Build (Android)

```sh
cd android
./gradlew assembleDebug   # app/build/outputs/apk/debug/app-debug.apk, installs as "Home Hub (debug)"
./gradlew test lint
```

Needs the Android SDK (platform 37) and a JDK. `local.properties` with `sdk.dir=…` is created per machine
and is not committed.

## Build (iPhone)

There is no Mac to build on: GitHub Actions builds and tests the iPhone app on a macOS runner (`.github/workflows/ios.yml`) and
uploads screenshots of every screen and an unsigned IPA. The Swift core also runs on Linux:

```sh
cd ios
swift test --build-system native   # HomeHubCore: every file in spec/fixtures, the setup link, the TV protocol
```

Installing on an iPhone (AltStore, free Apple ID): [docs/iPhone-Installation.md](docs/iPhone-Installation.md).

## IR Bridge

Parts: an M5Stack ATOM Lite and a Seeed Grove IR Emitter on its Grove port (no soldering; an M5Stack Unit IR on the
same port captures a remote's codes). Setup and firmware:
[esphome/README.md](esphome/README.md).

## Look

The look of the TV remote app (Neon CRT or Glass, ten colour palettes), chosen in Settings. Fonts: VT323 and
Fira Code (SIL Open Font License, see `licenses/`). App logos on the Android TV page: shapes from Simple Icons (CC0,
simpleicons.org); the brands are trademarks of their owners and the shapes only say which app a tile opens.

## Privacy

This repository is public. It contains no real addresses, device IDs, Wi-Fi names or passwords, and tests use
made-up values. See the hard rules in [AGENTS.md](AGENTS.md).
