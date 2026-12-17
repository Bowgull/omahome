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
| `setWords({hints:string[], phrases:string[], version:string})` | Once per launch (and when `version` changes). `hints` ≤ 100 (contextual strings). `phrases` (about 40,000, ~1 MB: zones, dungeons, items, NPCs from Polestar Codex) feed the custom language model when the engine supports it; build it in the background and cache it on the phone by `version`, never block the mic on it. |
| `begin({id})` | Finger down: take `id` starts (the page makes the ids; they only go up). Answers at once; asks for mic + speech permission if needed. Rejects while another take is still being said. |
| `end({id})` | Finger up. 0.25 s more audio, then the last words settle. The next `begin` may come straight away. |
| `drop({id})` | Throw the take away. |
| `prepare()` `start()` `stop()` → `{text, ms}` `cancel()` | The calls from before: one take without a number, for the page's small mics. `ms` = let-go to result. |

`available()` also says `takes: true` when `begin/end/drop` exist. Events (`addListener`):
- `state {id, s:'listening'}`: the mic is really open for this take.
- `partial {id, text}`: the whole text so far, never only the newest words.
- `level {db}`: about 20 a second, raw dBFS; the page maps −50…−12 → 0…1 with ^0.7, attack 50 ms, release 300 ms.
- `result {id, state:'said'|'empty'|'failed'|'cancelled', text, ms, why?}`: exactly one per take. If no final words arrive
  in 2 s, the last partial. `why:'interrupted'` = a call or the app going away cut it off: the page shows it, never sends it.
- `ended {reason}`: the calls from before only.

Takes may overlap (one recording, one finishing); at most two recognizers run at once, a third take records and waits.
The mic stays awake 10 s after a take, so the orange dot stays on that long.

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

## Alerts on the lock screen (2026-12-14, sheet 116)

No push service and no ntfy: the app waits on the laptop itself. Home Wi-Fi only.

- `GET /api/omahome/next?after=<id>` → `{last, wow, alerts:[{id, kind:'whisper'|'party'|'guild'|'say'|'other', title, body, path, name?, cls?, reply?}]}`.
  Answers at once when there is something newer than `after`, else holds the question up to 25 s. Without `after`: only
  `last`, no old news. Ids only go up, also after the server starts again. The laptop's switches decide what gets here.
- The app stays awake with mixed silence (`OmaAwake`, background mode `audio`) after it leaves the screen, and lets go
  when WoW has been closed for 30 minutes or the laptop hasn't answered for 10. Opening the app starts it again.
- While the app is on screen it shows no alerts. `path` is a deep link, as above; a tap fires `open`.
- A whisper with `reply` gets three buttons when held: Reply (text), One sec, Invite. They use `POST /api/send`.
- `OmaApp.alerts()` → `{state:'on'|'off'|'ask'}`: does iOS allow alerts. `OmaApp.alertsOn()` asks, or opens the iPhone's settings.

## App 1.2: hold any alert, and the quiet card (2026-12-16, sheets 132 and 133)

- `next` takes `card=<rev>` (empty at first). With it the answer also has `card:{title,body,rev}|null` (null = WoW is
  closed), answers at once when the card changed, and titles come without the coloured dot. Without it: as before.
- An alert may have `held:{look, panel:{name,tag?,col?,line,pic?}, asks?}`. `look` is whisper, party, guild, sold, level
  or attack: its icon, its buttons. `asks[<button>]` is exactly what that button posts to `/api/send`; `reply` gets his
  words in `text`. Nothing is sent without a press.
- Paths: `chat/defense` (the area's defense chat), `talents`, `sold`, `open` (the last page). A chat path opens
  the chat, mic off; the Talk button sends `talk/chat/<kind>/<name>`, which opens it listening (app 1.4, 2026-12-17).
- The app starts, changes and ends the card by itself. `OmaApp.live()` is gone.

## App 1.3: hold the quiet card (2026-12-16, sheet 140)

- `card` gains `held`, the same shape alerts have, with `look:"card"` and `asks` for wave, salute, bow, laugh and reload.
  An older server without it still works: the card shows, it just has no buttons.
- The card is now one silent alert (`oma-card`), not a Live Activity: Apple doesn't let those be held open. The app puts
  it back after the phone locks and after a button is pressed. Swiped away, it stays away until the app is opened.
