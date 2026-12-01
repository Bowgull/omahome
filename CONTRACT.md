# OmaHome build contract (2026-12-01)

The app (this repo) and the phone page + Aang (AiVatar, branch `omahome`, from `wow-home`) are built at the same time.
This file is the only agreement between them. Change it only together. Approved design: `PLAN.md` + mockups in
`mockups/omashu/remote/70-bumi/`.

## The page finds the app

- `const NATIVE = !!window.Capacitor?.isNativePlatform?.()`. In Safari everything keeps working as today.
- Stock plugins: `@capacitor/keyboard` (resize none, `keyboardWillShow {keyboardHeight}`, `keyboardWillHide`),
  `@capacitor/haptics`.
- Our plugins live in the app target, registered on the bridge, reached as `Capacitor.Plugins.<Name>`.

## OmaSpeech (hold-to-talk)

| Call | Does |
|---|---|
| `available()` → `{ok, onDevice, engine:'dictation'\|'sf', why?}` | Can we listen on this phone, and with what. |
| `prepare()` | Asks for mic + speech permission if needed and warms the audio session (called on touch-down). |
| `setWords({hints:string[], phrases:string[], version:string})` | Once per launch (and when `version` changes). `hints` ≤ 100 (contextual strings). `phrases` (about 40,000, ~1 MB: zones, dungeons, items, NPCs from Polestar Codex) feed the custom language model when the engine supports it; build it in the background and cache it on the phone by `version`, never block the mic on it. |
| `start()` | Starts listening with the words last set. |
| `stop()` → `{text, ms}` | Finishes; resolves with the final text. If no final arrives in 2 s, the last partial. `ms` = let-go to result. Hands the audio session back (music resumes). |
| `cancel()` | Stops, sends nothing, hands audio back. |

Events (`addListener`): `partial {text}` (whole text so far, never only the newest words), `level {db}` (about 20 a
second, raw dBFS; the page maps −50…−12 → 0…1 with ^0.7, attack 50 ms, release 300 ms), `ended {reason}`.

## OmaMouse (fast lane)

- `configure({host, port, key})`: kept in the Keychain. The page gets them from `GET /api/omahome/config` → `mouse`.
- `move({s, n, x, y})`: sends the existing 36-byte `OMV1` packet over UDP, byte-identical to
  `Laptop.movePacket` in `AiVatar/src/Core/src/omashuremote.ts` (HMAC-SHA256 with the laptop key, first 8 bytes).
  Fire and forget. The page keeps `/api/mv` as the fallback when `OmaMouse` is missing or `status().ok` is false.
- `status()` → `{ok, sent}`.

## OmaApp

- `info()` → `{version, build, expires}`: `expires` = ISO date from `embedded.mobileprovision` (null if not found).
  The page posts it to `POST /api/omahome/info`; Aang sends one ntfy warning 24 h before expiry.
- `live({on:boolean})`: starts / ends the lock-screen card. The page calls it with on = WoW running.
- Event `open {path}`: from deep links and notification taps. Paths: `talk` (open chat, start hold-to-talk at once),
  `chat/<kind>/<name?>` (kind = whisper, guild, party, say; open that chat, mic ready).
- Event `resume`: the app came back to the front (the page refreshes).

## Deep links and Control Center

- `omahome://talk` and `omahome://chat/<kind>/<name>` open the app and fire `open`.
- Lock card and Control Center (iOS 18 `ControlWidget`) share one widget extension: Talk (`OpenURLIntent` →
  `omahome://talk`), Reload WoW (`ReloadWowIntent`, runs without opening, POST `/api/send {act:"reload"}`).

## New Aang endpoints (all need the pairing cookie + `x-omashu: 1` on POST, home Wi-Fi only, as today)

| Endpoint | Does |
|---|---|
| `GET /api/omahome/config` | `{mouse:{host,port,key}, alerts:{say,guild,party,whisper,updates}, words:{hints[], phrases[], map[[spoken,becomes]]}}` |
| `POST /api/omahome/alerts` | Saves the four chat switches + updates switch. |
| `POST /api/omahome/info` | `{version, expires}` from the app. |
| `GET /api/updates` | Updates page, grouped by day. |
| `GET/POST /api/errands` | The errands list, stored on Aang. |
| `GET /api/bags`, `POST /api/use {bag, slot}` | Bag snapshot; one `/use <bag> <slot>` per tap. |
| `POST /api/send` (exists) | Answer drives the sent tick: ok → tick, anything else → ash + retry. |

ntfy: Aang posts to `https://ntfy.sh/<topic>`; the topic is a long random name kept in Aang's own config file, never
in a repo. Tap action URL = `omahome://chat/<kind>/<name>`.

## Added while building (2026-12-01)

- Couch Mode `GET /wow`: the WoW watcher's `wow.json` (game version, out-of-date add-ons) for the Updates page; 404
  until the watcher has written it.
- `POST /api/inbox/seen {name}`: marks a whisper thread read. `GET /api/errands/find?q=`: the add sheet's search
  (items, trainers and skills, quests and places from `omahome-codex.json`).
- `/api/poll` also carries `inbox` (unread whispers per person), `upd` (the Updates line on Now) and `bagsAt`.
- Config `words` also carries `letters` (letter names, for spelled-out abbreviations). Phrases come from
  `GET /api/omahome/words`, fetched only when `words.version` changes.
- Bags ride the chat strip from OmaChat: `{omashu-bags} <list> <i>/<n> <bag>.<slot>.<id>.<count>,...` (oma-suite
  branch `omachat-bags`), parsed by Aang like the guild list.
- `omahome://updates` opens the Updates page (`open {path:'updates'}`), used by update alerts.
