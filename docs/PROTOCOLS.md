# Protocols

What every device speaks. This is the spec the iOS app is written from, so keep it exact. Every section says what
was **verified on the real device** and what is only taken from documentation. All addresses and IDs below are
made up (`192.0.2.x` is a documentation range, device IDs are invented).

## Shelly (Gen2 / Gen3 devices)

Verified on: Plus 1PM (Gen2), Plus 2PM (Gen2), Plug S MG3 (Gen3), 2026-11-10. No authentication enabled.

### Discovery
- mDNS service `_shelly._tcp` on port 80. TXT records seen: `gen=2` (or `3`), `app=Plus1PM`, `ver=1.0.7`. The instance
  name is the device ID (`shellyplus1pm-<12 hex digits, the MAC>`), the host name `<ID>.local`.
- Fallback when mDNS misses a device (some networks, iOS without entitlements): probe `GET http://<ip>/shelly` on every
  address of the /24. A Shelly answers JSON with `id`, `model`, `gen`; other hosts answer HTML or nothing. Use a short
  timeout (about 2 s) and many parallel probes.

### Identity
`GET /rpc/Shelly.GetDeviceInfo` → `{ "name": null, "id": "shellyplus1pm-…", "model": "SNSW-001P16EU", "gen": 2,
"app": "Plus1PM", "ver": "…", "auth_en": false, … }`. `name` is null until the user names the device in the Shelly app;
our own names for outputs are stored in the app, not on the device.

### Outputs and state
Each relay channel is one output, addressed by `id` (0 for single-channel devices; the 2PM has 0 and 1; the Plug S MG3
has 0).
- `GET /rpc/Switch.GetStatus?id=0` → `{ "id": 0, "output": true, "apower": 7.6, "voltage": 230.4, "temperature":
  { "tC": 38.7 }, … }`. `apower` is the power in watts, `voltage` in volts. Not every device reports every field: the
  parser must treat all but `output` as optional.
- `GET /rpc/Shelly.GetStatus` → everything in one object, with keys `switch:0`, `switch:1`, … (use this to read all
  channels of a device in one request).
- `GET /rpc/Switch.Set?id=0&on=true` (or `false`) → `{ "was_on": false }`. The response is the state *before* the
  change, so read the status back to show the new state.
- `GET /rpc/Switch.Toggle?id=0` → `{ "was_on": false }`, same rule.

Verified: reading all fields above, `Switch.Toggle` and `Switch.Set` on a 1PM, read-back after 2 s showing the new
state and a power draw.

The app sends every call as JSON-RPC `POST /rpc` with `{"id": n, "method": "…", "params": {…}}` and reads `result`, or
`error.message` on failure: `{"id":1,"src":"<device id>","error":{"code":404,"message":"No handler for Switch.Nope"}}`.
Verified with reads on Gen2 and Gen3, and switching/timers through the app (2026-11-10).

### Timers (auto-off / auto-on)
Run on the device itself: they work without the app and without the cloud.
- `GET /rpc/Switch.GetConfig?id=0` → `{ "id": 0, "name": null, "auto_off": true, "auto_off_delay": 420.00, "auto_on": false,
  "auto_on_delay": 60.00, "initial_state": "restore_last", … }`. Delays are in seconds. `initial_state` (after power loss)
  is `restore_last`, `match_input`, `on` or `off`.
- Verified: reading the config on all five devices (2026-11-10). Two outputs use auto-off.
- Changing it: `Switch.SetConfig` with `{"id":0,"config":{"auto_off":true,"auto_off_delay":420}}` → `{"restart_required":false}`.
  Verified 2026-11-10 by the user through the app.

### Schedules
`GET /rpc/Schedule.List` → `{"jobs":[],"rev":0}` on every device (verified: none in use). Schedules would run on the
device (`Schedule.Create`, cron-like `timespec`, sunrise/sunset possible); not needed now.

### Not verified here (from Shelly's documentation)
- Live updates: WebSocket on `/rpc` delivers `NotifyStatus` / `NotifyEvent` frames. Polling every few seconds while
  the screen is visible is the simple fallback.
- Authentication: Gen2/Gen3 use HTTP digest authentication when enabled in the device settings (`auth_en: true`).
- Gen1 devices (`/relay/0?turn=on`) are out of scope; none in the household.

## IR Bridge (M5Stack ATOM Lite, ESPHome)

Config and setup: `esphome/`. The bridge's host name is `ir-bridge.local` unless changed in the config (mDNS: at home only, not through the VPN, so the app stores the address).

- ESPHome `web_server` (version 3) on port 80, HTTP **digest** authentication (RFC 2617; `auth: type: digest` in the config).
- The server answers 403 to a request whose `Origin` header is not its own: send no `Origin` header.
- Press a button: `POST /button/<name>/press`, where `<name>` is the button's **name** (not an id), percent-encoded:
  `POST /button/Amp%20Volume%20Up/press` → HTTP 200 with an empty body. Unknown name → 404.
- State of a button: `GET /button/<name>` → JSON; buttons have no state, so this only proves they exist.
- Digest details (ESPHome 2026.10 source, `web_server_idf.cpp`): challenge `Digest realm="Login Required", qop="auth",
  nonce=…, opaque=…`, MD5. The bridge does not remember its nonces, so a client may reuse one challenge for every
  request (counting `nc` up) and only fetch a new one on a 401; the app does that, so a key press is one request.
  Parsing and responses: `core/Digest.kt`, cases in `spec/fixtures/digest-auth.json`.
- A `POST` needs a `Content-Length` header (an empty body is fine, `curl -d ''`); without one the bridge answers 411.
- Verified on the real ATOM Lite (ESPHome 2026.10.2, 2026-11-11): the URL scheme, digest login (401 without, 200 with),
  presses arriving as IR. Not yet verified: the Unit IR's receiver pin.
- One-way: the amplifier reports nothing, so the bridge cannot tell the app the volume, input or power state.

### Onkyo A-9050 codes
Onkyo codes are NEC with address bytes `D2 <device id>`: `D2` is Onkyo, the second byte selects the device. The classic
Onkyo amplifier id `6D` (most databases, including Flipper-IRDB's "Onkyo / Amplifier") **does nothing on the A-9050**.
A sweep over all 256 ids with Volume Down found id `03`, which matches Flipper-IRDB's `_Converted_/IR_Plus/O/ONKYO/A-Serie.ir`
(Onkyo's A-series integrated amps; it uses ids `03` and `04`). Confirmed on the A-9050, 2026-11-11:

| Key | Id / key | ESPHome `transmit_nec` |
|---|---|---|
| Volume + | 03 / 0x02 | address `0x03D2`, command `0xFD02` |
| Volume − | 03 / 0x03 | `0x03D2`, `0xFC03` |
| Mute (toggle) | 03 / 0x05 | `0x03D2`, `0xFA05` |
| Power (toggle) | 04 / 0xCB | `0x04D2`, `0x34CB` |
| Input next | 04 / 0x1E **+ repeat codes** | raw, see below |
| Input previous | 04 / 0x1F **+ repeat codes** | raw, see below |

The input keys were captured from the original remote with the Unit IR (2026-11-14). The remote sends them like a short
hold: the NEC frame, then NEC repeat codes (9 ms mark, 2.25 ms space, 560 µs mark) 108 ms apart. The A-9050 ignores a
bare input frame (that is why the database codes seemed not to work), so the config sends them with `transmit_raw`:
frame, then two repeat codes. Volume, mute and power need no repeats. The remote has no key per input, only
next/previous.

Tried and **not working**: power 03/0x04 and "OFF" 04/0x47 (so no discrete on/off is known), and the database's
per-input codes (03/0x1B CD, 03/0x15 tape, 03/0x46 FM).

ESPHome sends NEC low byte first: address `D2 03` is `0x03D2`, and the command word is the key plus its inverse in the high
byte, `(~k << 8) | k`. The codes live in `esphome/atom-lite-ir.yaml`.

**Range:** the ATOM Lite's built-in LED and the Unit IR's LED (Grove yellow wire, GPIO26; receiver on white, GPIO32)
both reach only a short distance. Raising the pin drive from 20 to 40 mA made no real difference (tested, reverted).
So the firmware sent everything through the Unit IR, right at the amp's IR window on a Grove cable. Since 2026-11-24 a
**Seeed Grove IR Emitter** (TSAL6200, narrow beam of about ±17°, several metres) takes its place on the same pin
(GPIO26, yellow wire; same firmware), aimed so it reaches the amp and the TV from one spot. A faulty Grove cable first
looked like a dead emitter: check with "Test IR LED" on the bridge's web page and a phone's selfie camera, which shows IR.

## Hisense TV (58A6FG, VIDAA)

Three ways reach this TV. The **TV page uses the first** since 2026-12-12; Wake-on-LAN stays for switching it on from
deep standby; IR is only left for actions.

1. **Its own remote protocol (VIDAA), below:** keys, power, direct input switching, volume, with the TV reporting back.
2. **UPnP and Wake-on-LAN** (from `tv-remote`, "Android TV stick and the TV's network volume" below): volume and mute
   over UPnP RenderingControl (port 38400, plain HTTP + SOAP, no pairing), used by the Android TV page's volume keys;
   power on by Wake-on-LAN.
3. **IR through the bridge** (the table further down): the bridge still has the TV's buttons, and an action step can
   press power, source or mute. No page uses them any more.

### The remote protocol (VIDAA): MQTT over TLS, port 36669

The protocol Hisense's own app speaks. Worked out by the `vidaa-control` project (MIT) and tried against the real TV on
2026-12-12 (protocol version 3290) with a throwaway probe outside this repo. Home Hub has its own small client
(`core/Vidaa.kt`, `core/Mqtt.kt`, `net/VidaaClient.kt`; Swift: `Vidaa.swift`, `Mqtt.swift`); cases with made-up values:
`spec/fixtures/vidaa.json`.

- **Transport:** MQTT 3.1.1 (clean session, keep-alive 60 s, everything at QoS 0) over TLS. **The TV asks for a client
  certificate issued by Hisense's "RemoteCA"**; without it the handshake fails. That certificate and its private key
  are Hisense's and are **never part of this repo or the app** (AGENTS.md): the user imports them once per phone from a
  PEM file (Settings > TV, "Remote control"), and they are stored encrypted (Android Keystore / iOS Keychain). The
  file holds one `CERTIFICATE` and one `PRIVATE KEY` (PKCS#8) or `RSA PRIVATE KEY` (PKCS#1) block, in one file or two.
  The TV's own certificate is self-signed: its SHA-256 is recorded at pairing and required afterwards ("keep the TV
  pinned", as for the stick). The host is resolved with `LanHttp.resolveLan` first, like every socket.
- **Login scheme by protocol version:** `transport_protocol=<n>` in the TV's UPnP description
  (`GET http://<tv>:38400/MediaServer/rendererdevicedesc.xml`, through the LAN HTTP client): 3290 and up "modern",
  3000–3289 "middle", below "legacy"; when the TV does not say, all three are tried, newest first.
- **A TV without a renderer (2026-12-18):** a 2025 Hisense model (seen on the network, not yet paired) has port 36669
  open but no renderer on 38400 and no SSDP answer. "Choose the TV" therefore also tries port 36669 on every address
  without a renderer (a connect only) and lists such a TV as "Hisense TV · remote only": stored with port 0 and an
  empty control path (`AudioTv.hasRenderer` false), no UPnP volume, the remote and Wake-on-LAN as usual. Pairing gets
  no protocol version from it and tries every login scheme. **Not verified:** that this model takes the same
  certificate and which scheme it wants.
- **First login (pairing):** from a client id `u` shaped like a MAC address (`AA:BB:CC:DD:EE:FF`, the exact spelling
  counts) and the time `t` in seconds: client id `u$his$<R>_vidaacommon_001` with `R` = first 6 characters of
  `MD5("38D65DC30F45109A369A86FCE866A85B$" + u)` (upper-case hex); user name `his$<t XOR 0x5698_1477_2b03_a968>`
  (legacy: `his$<t>`); password `MD5(t + "$" + V)` with `V` = first 6 characters of
  `MD5("his" + (digit sum of t mod 10) + suffix)`, suffix `h!i@s#$v%i^d&a*a` (modern) or `h*i&s%e!r^v0i1c9`.
  **Which id:** the app first uses an id of its own, made at pairing (`02:` + five random bytes), so that two phones
  never share one MQTT session (a second connection with the same client id throws the first one out). If the TV
  refuses that login (CONNACK other than 0), it retries with the TV's own MAC address from Settings > TV as the id:
  that is what the probe used on the real TV. **Whether the TV accepts an id of the phone's own is not verified yet.**
- **Pairing, on the user's action only:** publish `vidaa_app_connect`
  (`{"app_version":2,"connect_result":0,"device_type":"Mobile App"}`); the TV shows a **4-digit PIN for a few seconds**;
  publish it as a number (`{"authNum":1234}`) to `authenticationcode`; the TV answers on
  `…/ui_service/data/authenticationcode` (or `…/authentication`) with `{"result":1}`; then publish
  `{"refreshtoken":""}` to `gettoken` and an empty `authenticationcodeclose`; the TV answers on
  `…/platform_service/data/tokenissuance` with `accesstoken`, `refreshtoken` and their lifetimes in days (7 and 30
  when missing). The app sends the PIN the moment the fourth digit is typed, waits 10 s for each answer, and on a
  wrong or late PIN asks for a new one on the same connection.
- **Later logins:** the same client id and user name, the **access token as the password**. Within five minutes of its
  end: the refresh token as the password, then `gettoken` with it; the new tokens replace the stored ones. Both run
  out, or the TV refuses the login: pair again. (Refresh follows `vidaa-control`; not yet seen on the real TV.)
- **Topics** (`{c}` = client id; commands under `/remoteapp/tv/`, answers and broadcasts under `/remoteapp/mobile/`):

| Direction | Topic | Payload |
|---|---|---|
| to TV | `tv/remote_service/{c}/actions/sendkey` | the key name as text: `KEY_POWER`, `KEY_UP`/`DOWN`/`LEFT`/`RIGHT`, `KEY_OK`, `KEY_RETURNS` (back), `KEY_HOME`, `KEY_MENU`, `KEY_EXIT`, `KEY_INPUT` (input menu; `KEY_SOURCE` does nothing), `KEY_VOLUMEUP`/`KEY_VOLUMEDOWN`, `KEY_MUTE` |
| to TV | `tv/ui_service/{c}/actions/changesource` | `{"sourceid":"HDMI2"}`: **the TV's own id from its source list**, never a number |
| to TV | `tv/ui_service/{c}/actions/sourcelist`, `…/gettvstate`, `tv/platform_service/{c}/actions/getvolume` | empty; the answers come on the topics below |
| from TV | `mobile/{c}/ui_service/data/sourcelist` | `[{"sourceid","sourcename","displayname",…}]`; `displayname` is the label the user set on the TV ("Console"), else the plain name; the tuner's ends in "▶" (dropped in the app). The TV lists its HDMI ports in an order of its own (`HDMI2` before `HDMI1`): the app puts inputs that differ only in their number in the order of that number, in the places they had |
| from TV | `mobile/broadcast/ui_service/state` | `statetype`: `sourceswitch` (with `sourceid`, `sourcename`, `displayname`) = that input is on screen; `fake_sleep_0` = standby; `remote_launcher` = home or the input menu; `app`, `livetv` (from `vidaa-control`, not seen here) |
| from TV | `mobile/broadcast/platform_service/actions/volumechange` (older: `…/ui_service/volume`) | `{"volume_type":0,"volume_value":46}` = the level; `volume_type` 2 = the mute flag (1 = muted). A volume read sends both |

- **State is the TV's, never assumed** (`VidaaTvState.apply`): right after the subscriptions the TV sends its last state;
  every change is broadcast within about 0.1–0.2 s. The page lights the input in use, shows the level and "MUTED" and
  the power key only from these messages. After Mute the app reads the volume back; `KEY_MENU` sends no state.
- **Power:** `KEY_POWER` toggles. Off puts the TV in quick-start standby (`fake_sleep_0`), where the connection stays up
  and `KEY_POWER` switches it on again in about 3.5 s. Later the TV drops into deep standby and answers nothing: then
  only Wake-on-LAN brings it back (how long that takes was not measured). So the page keeps both: the power key (which
  falls back to Wake-on-LAN when nothing is connected) and Wake.
- **Connection life:** as for the stick: connected while the TV page or a custom page with the TV's blocks is visible,
  retry with backoff (0.5 s … 8 s), a ping every 25 s, 75 s of silence counts as gone.
- **The Android TV page's volume too** (2026-12-12): once this phone has the certificate and a pairing, and "Volume keys
  control the TV" is on, the Android TV page's volume and mute keys (and its custom-page volume block) go here and show
  the level the TV reports; the page connects to the TV for that. UPnP is then not used at all, not even to read the
  level: on the real TV every UPnP request made it ask on screen whether the phone may control it. Without a pairing
  the keys go over UPnP as before, and to the stick when no TV is set up.
- **Volume on the amplifier (2026-12-18):** a TV that plays through the amplifier over optical has no volume of its
  own (its remote says "not available"). Settings > TV, "Volume keys control": Amplifier, TV or Stick (stored as
  `ampVolume` and `tvVolume`; the amplifier wins while the IR Bridge is set up). With Amplifier the volume and mute
  keys of the TV and Android TV pages send the amplifier's IR keys; no page and no menu line shows a level or a mute
  state then (the amplifier reports nothing), and a failed key shows "Amplifier: …". Tried on the Android phone with
  the real amplifier (the user, 2026-12-18); the iPhone side only in the core tests.
- **Android TV page, key order (2026-12-18):** Home, Menu, Back; below them Keyboard, Mic, Mute: the TV page's places.
- **Verified on the real TV from the app (Android, 2026-12-12):** certificate import, pairing with the PIN, the keys,
  and that the Android TV page's volume keys no longer make the TV ask on screen.
- **Not verified on the real TV:** which client id it accepted (the phone's own or the fallback, above), token refresh, two phones connected at once,
  whether a screensaver blocks commands, app launch (not built).

### IR

Its remote is Bluetooth only (nothing to capture), but the TV itself **accepts IR**: verified 2026-11-14 with codes from
Flipper-IRDB's VIDAA sets (`TVs/Hisense/Hisense_32A4HAU.ir` and `Hisense_55E7KQ.ir`, identical): NEC extended, address
`00 BF` (ESPHome `0xBF00`), key `k` sent as `(~k << 8) | k`. Hisense's Google TV models use other codes (NEC `04 00`).

| Key | k | Verified |
|---|---|---|
| Power (toggle) | 0x0D | yes, switches off |
| Source (input menu) | 0x12 | yes |
| Up / Down / Left / Right | 0x16 / 0x17 / 0x19 / 0x18 | yes (menu navigation) |
| OK | 0x15 | yes |
| Back | 0x48 | yes |
| Mute | 0x0E | yes |
| Volume − / + | 0x43 / 0x44 | yes, both (+ confirmed by the user 2026-11-17). On the bridge as "TV Volume Down" / "TV Volume Up" since 2026-11-17 (the TV (IR) page); the UPnP volume from tv-remote is ported too |

## UGREEN HDMI switch (5 inputs)

IR only. Codes captured from its remote with the Unit IR (2026-11-17): NEC, address bytes `80 7F` (ESPHome `0x7F80`).
The remote sends every key as the frame plus one or two NEC repeat codes, so the bridge sends frame + one repeat
(`transmit_raw`, like the amp's input keys). Not yet tested from the bridge.

| Key | k |
|---|---|
| 1 / 2 / 3 / 4 / 5 | 0x05 / 0x09 / 0x07 / 0x1B / 0x08 |
| Next | 0x1F |

## Android TV stick (waipu.tv 4K) and the TV's network volume

Ported from `tv-remote` on 2026-11-17 (its code in `android/.../tv/`, unchanged apart from the package, Home Hub's
theme and the LAN check below). These are tv-remote's own notes, taken over as they were; file names refer to the
`tv` package.

The same protocol Google's own remote uses. Reference: `tronikos/androidtvremote2`
(`polo.proto` for pairing, `remotemessage.proto` for control). The stick advertises
`_androidtvremote2._tcp` over mDNS.

- **Pairing, port 6467, TLS** with our client certificate. Messages are length-prefixed
  (varint) protobuf `OuterMessage`, `protocol_version = 2`, `status = 200`:
  pairing request → ack → options → options → configuration → ack, then the TV shows a
  6-digit hex code. Secret = SHA-256 over client modulus, client exponent, server
  modulus, server exponent (unsigned big-endian, no leading zero byte) and the code
  *without its first byte*; the first code byte must equal the first hash byte (typo
  check). Send the hash as `Secret`; `SecretAck` means paired.
- **Control, port 6466, TLS**, same framing, `RemoteMessage`. The TV sends configure → we
  answer with the features we offer; set_active → we answer; ping request every ~5 s → we
  must answer with the same value or the TV drops us. Keys are `remote_key_inject`
  (Android key code; direction `SHORT = 3`, or `START_LONG = 1` / `END_LONG = 2` for a
  held key – "smooth press"). OK always goes down and up with the finger, so holding it is a
  long press on the TV (an app's options on the home screen).
- **What the TV tells us** (`TvState`, applied by the pure function `TvState.apply`):
  `remote_start` (field 40) = power state, `remote_set_volume_level` (50) = volume,
  `remote_ime_key_inject` (20) = current app package and the focused text field,
  `remote_ime_show_request` (22) = a text field got focus (we open the keyboard bar),
  `remote_voice_begin` (30) = voice session id after we send the Search key.
- **What we send besides keys:** text = `remote_ime_batch_edit` (21) with the counters from
  the last ime message (backspace and Enter are plain DEL/ENTER keys); app launch =
  `remote_app_link_launch_request` (90) with a deep link, or `market://launch?id=<package>`
  for any installed app; voice = after Search key and the TV's voice_begin, echo it, stream
  16-bit 8 kHz mono PCM in chunks of at least 8 KB (`voice_payload` 31), end with
  `voice_end` (32).
- **Observed on the real waipu.tv 4K stick:** supports all features (code 639). It reports
  power and the current app, **but not its volume**: the volume message has no maximum or
  level and nothing arrives when volume keys are pressed (volume lives on the TV over
  HDMI-CEC). So the app shows a level or mute state only when a device reports a maximum.
  Remote ATV shows "VOL 0" for the same reason.
- **The TV itself (Hisense VIDAA, found by probing the real one):** the stick's volume keys only reach the TV over
  HDMI-CEC, which is unreliable and reports nothing back. VIDAA TVs run a UPnP/DLNA media renderer (port 38400,
  SSDP, description at `/MediaServer/rendererdevicedesc.xml`): its standard `RenderingControl` service answers
  `GetVolume`/`GetMute` and accepts `SetVolume`/`SetMute` (0-100) over plain HTTP + SOAP, no pairing (`TvAudio.kt`:
  `AudioClient`, `Upnp`; SSDP can miss the TV, so `discoverAudioTvs` also probes the phone's /24 for the port).
  Power on = Wake-on-LAN magic packet to the MAC the user types in (`Wol`; the TV's Wi-Fi/network MAC, from the
  neighbour table or the TV's network info); the TV must have wake-on-LAN/Wi-Fi enabled. **It only wakes the TV from real
  standby** (verified with a laptop: the TV was silent on the network, the packet brought it up in about 6 s). Right after the
  user powers off with the original remote the TV is in quick-start standby (screen dark, UPnP and port 36669 still answer)
  and ignores the packet; a few minutes later it drops into real standby. VIDAA's
  own remote protocol (MQTT over TLS on port 36669) needs a client certificate issued by Hisense's "RemoteCA":
  without it the TLS handshake fails, and Hisense's key must not be copied into this repo. (tv-remote stopped here.
  Home Hub has spoken that protocol since 2026-12-12, with a certificate the user imports: "Hisense TV" above.) **Tried and dropped: the phone as a Bluetooth HID remote** (LE HID over
  GATT and classic `BluetoothHidDevice`, both worked on the phone and were visible to a laptop scan), but the TV's Bluetooth
  device list never showed the phone (it listed the waipu stick, an audio adapter and its own remote): it filters on something
  an Android app cannot set (device class / GAP appearance). Power-off and input switching therefore need a Wi-Fi IR bridge
  (Broadlink-style) or the Hisense app; Home Hub's IR Bridge (the ATOM Lite) did exactly that until the TV page moved
  to the TV's own protocol.
- **Connection life:** the app connects while a page with the remote is visible (in Home Hub: the Android TV page or a
  custom page with its blocks, never Settings) and closes the connection otherwise; the loop retries with backoff
  (0.5 s … 8 s), re-finds the TV by its mDNS name when its address changed (AGENTS.md: the one discovery exception), and stops with a message if the pinned certificate no
  longer matches.
- **Identity:** an RSA key and self-signed certificate generated in the Android
  keystore (`Identity` in `Tls.kt`); the TV accepts any client certificate and
  remembers the one it paired with. The key never leaves the device.
- **Two phones on one stick (2026-12-12):** tv-remote named the certificate "tvremote" and the pairing client "Home Hub"
  on every phone. Pairing the iPhone with the stick then made it forget the Android phone, which was refused from then
  on (TLS alert `certificate unknown` right after the handshake). Which of the two names the stick goes by is not
  known. The Android app now lists itself as "Home Hub" and four hex digits of its certificate (`pairingClientName`)
  and gets a certificate named after itself (`CN=homehub-<random>`); an old "tvremote" identity is replaced once, when
  the user pairs. **Not verified on the real stick yet:** that both phones stay paired. The iPhone app does the same
  (`pairingClientName` in the core, the same cases in `spec/fixtures/pairing-name.json`; `Identity.renewLegacy`); a
  build with it changes nothing for a pairing that works, the identity is replaced only when the user pairs again.
- **"Pair again":** a connection that the stick closes before it has sent a single message, three times in a row, shows
  "Pair again" (menu, page, chip); the loop keeps retrying (0.5 s … 8 s) and the link is up only from the first message.
  On iOS a handshake alert about the client certificate (bad, unsupported, revoked, expired, unknown, access denied)
  counts the same, in case the stick says it before the connection is ready (TLS 1.2).
- If something here turns out wrong on the real stick, fix this section too.

**In Home Hub:** the stick sees the client as "Home Hub" (pairing service name, configure vendor and package;
2026-11-17), tv-remote as "TV Remote". The Keystore key alias and certificate subject stay tv-remote's, so the
pairing made with them stays valid. Every socket of the TV code (TLS to the stick, UPnP HTTP to the TV, the DIAL request, the /24 probe)
resolves its host with `LanHttp.resolveLan` first and refuses anything outside the LAN, like the HTTP client. Wake-on-LAN
sends only to LAN addresses and the limited broadcast 255.255.255.255; SSDP uses the multicast group 239.255.255.250.
Neither leaves the local network. The TV page's volume keys go over the TV's own protocol (see the Hisense section),
and so do the Android TV page's once the TV is paired; tv-remote's UPnP volume is what is left without a pairing.

