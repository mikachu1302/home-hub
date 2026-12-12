# Shared test fixtures

Sample device responses and the result every platform must produce from them. The Android unit tests and the Swift
core tests (`ios/Tests`) read these same files, so both apps are proven to agree. Don't copy the data into platform tests.

**All values are made up** (device IDs, MAC addresses, firmware strings). The shapes follow real responses observed on
Shelly Plus 1PM / Plus 2PM (Gen2) and Plug S MG3 (Gen3) devices.

Format: one JSON object per file, most of them `{"description": "...", "cases": [...]}` (`digest-auth.json`,
`ir-keys.json`, `setting-keys.json` and `vidaa.json` have their own shape, explained in their `description`). Each case has a
`name`, an `input` and an `expected` result. An `input` that is a JSON string is the raw response text as received (used for non-JSON or
broken answers); any other `input` is a JSON document, passed to the parser as its text.

| File | Parser |
|---|---|
| `shelly-identity.json` | `GET /shelly` → device identity, or `null` when it is not a Gen2+ Shelly |
| `shelly-rpc.json` | JSON-RPC envelope → `result`, or the error message |
| `shelly-switch-status.json` | `Shelly.GetStatus` result → the switch outputs |
| `shelly-switch-config.json` | `Switch.GetConfig` result → the timer settings |
| `delay-format.json` | seconds → the label the UI shows |
| `watts-format.json` | power draw in watts → the label the UI shows |
| `room-grouping.json` | outputs with a room → room headings and their outputs |
| `custom-pages.json` | stored or shared custom pages → the pages the app reads (forgiving reader, pages from before sections) |
| `menu-order.json` | saved menu order and custom pages → the menu from top to bottom |
| `setup-share.json` | setup link (QR code) → household settings, or the error shown |
| `action-run.json` | an action's steps and what each returned → the header lines, the pauses and the result |
| `ir-keys.json` | the IR Bridge's keys: labels, bridge names (must match the firmware), the action editor's keys, press paths |
| `digest-auth.json` | `WWW-Authenticate` headers → the challenge; request values → the digest `response` |
| `setting-keys.json` | every stored setting key and its class (household, preference, state), for both apps' tripwire tests |
| `vidaa.json` | the Hisense TV's remote protocol: MAC spelling, protocol version → login scheme, the MQTT login, MQTT packets (bytes), the TV's messages → state, PIN answer, tokens, PEM import (its own shape, see its `description`) |
| `pairing-name.json` | a phone's certificate bytes → the name the Android TV stick lists it under |
| `lan-address.json` | IP address literal → whether the LAN-only client may talk to it |
