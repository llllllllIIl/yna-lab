# YNA Lab Bridge — API

Base URL: `http://<PC address or Tailscale name>:8765`. JSON uses camelCase.

## Access

- Only requests from the local network (10/8, 172.16/12, 192.168/16, 169.254/16), Tailscale (100.64/10, fd7a:115c:a1e0::/48) and the PC itself are accepted; anything else gets `403`.
- The `Host` header must be an IP address, `localhost`, a single-label name, `<this PC's name>.local` or `*.ts.net` (DNS-rebinding protection).
- Every route except `GET /health` and `POST /pair` needs the device token: `Authorization: Bearer <token>`, also for WebSockets; `?token=<token>` for the players and the old app, that cannot send headers. Missing or invalid token: `401 {"error":"non abbinato"}`. `503` when the bridge cannot read its own settings: try again, the pairing is still valid.
- New fields and messages can appear at any time: ignore the ones you do not know.

## Pairing

| Route | Body | Response |
|---|---|---|
| `GET /health` | — | `{"name":"YNA Lab","version":"2.0.0+…","hostname":"PC-CASA","id":"<guid>","api":2}`. `id` never changes: it tells this PC from another one that got the same address |
| `POST /pair` | `{"code":"123456","deviceName":"iPhone"}` | `200 {"token":"…","id":"<guid>","name":"PC-CASA"}` · `401 {"error":"codice errato"}` · `429` after 5 wrong codes (locked for 5 minutes) |
| `GET /pairing` | — | HTML page with the QR code and the 6-digit code. **Only from the PC itself** with a `localhost` host. The code changes after every successful pairing and every 10 minutes. |
| `GET /network` | — | `{"id":"<guid>","name":"PC-CASA","port":8765,"addresses":[{"host":"192.168.1.20","kind":"lan"},{"host":"pc-casa.local","kind":"mdns"},{"host":"100.101.102.103","kind":"tailscale"}]}`, best first. `kind`: `lan`, `hotspot` (the iPhone's), `mdns`, `tailscale` |

The QR code contains `ynalab://pair?v=1&id=<guid>&name=<PC name>&code=<6 digits>&p=8765&h=<address>&h=<address>…` (at most 6 addresses, best first). The app always asks before pairing.

Store the token in the iPhone Keychain. It does not expire. Never send it to a PC whose `id` is different.

## PC status and actions

| Route | Body | Response |
|---|---|---|
| `GET /status` | — | `{"hostname":"…","cpu":25.5,"ram":82,"gpu":2.3,"streaming":false,"shutdownAt":null}` (`gpu` may be `null`; `shutdownAt` is ISO-8601 while a shutdown is scheduled) |
| `POST /actions/lock` | — | `204` |
| `POST /actions/sleep` | — | `202`: the PC goes to sleep a moment after the answer |
| `POST /actions/shutdown` | `{"delayMinutes":5}` (0–120) | `204`, in place of the one already scheduled · `400` out of range or without the minutes · `500` with a sentence when Windows refuses |
| `POST /actions/cancel-shutdown` | — | `204` |

Latency is measured by the phone (round trip of `/health`).

## Claude's chats on the PC

The bridge follows the session files that Claude Code writes on this PC (desktop app and terminal) and knows which chats are open and what they are doing. Times are ISO-8601 in UTC without fractions (`2026-12-22T09:41:00Z`).

**Chat**

```json
{"id":"<guid>","title":"Rendering","project":"rendering","state":"done","activity":null,"since":"2026-12-22T09:39:00Z",
 "updatedAt":"2026-12-22T09:39:00Z","lastUser":"Rifai la cucina con la luce della sera","lastClaude":"Ecco tre versioni con la luce delle 19:30.",
 "images":3,"thumbnails":["12","13","14"],"unread":true,"reply":["note","copy","screen"],"question":null}
```

- `state`: `working` (Claude is busy; `activity` says on what, in Italian) · `needs_approval` · `asks` (a question with options is open) · `done` (open on the PC, waiting for the user) · `closed` (not open anywhere).
- `since`: when the state began. `images`: pictures shown to the user in the last turn; `thumbnails`: up to 4 of them.
- `reply`: how an answer can be sent, best first (see below).
- `question` (state `asks`): `{"id":"…","items":[{"header":"Versione","text":"Quale porto in 4K?","multi":false,"options":[{"label":"La prima","detail":"Luce calda"}]}]}`.

**Message**

```json
{"id":"<uuid>","role":"claude","text":"Ecco tre versioni…","at":"2026-12-22T09:39:00Z","work":{"seconds":840,"tools":37},
 "images":[{"id":"12","width":1600,"height":1000,"caption":"Versione 1"}]}
```

`role` is `user`, `claude` or `note` (sent by another chat; a reply of the user sent as a note is `user`). `work` is present on the message that ends a long turn.

| Route | Answer |
|---|---|
| `GET /chats?query=&limit=40&before=<updatedAt>` | `[Chat]`: open ones first, then the most recent. `query` searches titles and messages, ignoring case and accents |
| `GET /chats/{id}/messages?limit=40&before=<message id>` | `{"chat":Chat,"messages":[Message],"more":true}`, oldest first within the page · `404` |
| `GET /chats/{id}/images/{image}?w=800` | JPEG at most `w` pixels wide (original size without `w`), `ETag` · `404` |
| `POST /chats/{id}/reply` | body `{"text":"Vai con la seconda","via":"auto","clientId":"<guid>"}` → `202 {"deliveryId":"…","via":"resume"}` · `404` · `409 {"error":"…"}` when that way is not possible now. The same `clientId` is never sent twice |
| `POST /chats/{id}/read` | `204`: the chat and its notifications are read |
| `POST /chats/{id}/open` | `204`: brings that chat to the front on the PC, to go on from the remote screen · `409` |

Ways to reply (`via`; `auto` takes the first one of `reply`):

- `resume`: the chat is closed. Claude continues it with a real message of the user.
- `note`: the chat is open. The text reaches it as a message from another Claude session that says who wrote it; it cannot approve anything.
- `copy`: continues in a copy of the chat; the window open on the PC does not change.
- `screen`: not a delivery. Open the chat with `/open` and type on the remote screen.

## Notifications

A notification is born when a chat finishes its turn and has pictures to show, asks something, waits for an approval or stops with an error. The calls made by YNA Lab never notify.

```json
{"id":"…","kind":"images","chat":{"id":"<guid>","title":"Rendering"},"text":"Ha 3 immagini da mostrarti","at":"2026-12-22T09:39:00Z",
 "images":[{"id":"12","width":1600,"height":1000,"caption":"Versione 1"}],"read":false}
```

`kind`: `images`, `question`, `approval`, `done`, `failed`.

| Route | Answer |
|---|---|
| `GET /notifications?limit=50` | `[Notification]`, newest first |
| `POST /notifications/read` | `{"ids":["…"]}` or `{"all":true}` → `204` |
| `GET /notifications/settings` | `{"images":true,"question":true,"approval":true,"done":false,"failed":true,"muted":["<chat id>"]}` |
| `POST /notifications/settings` | same shape → `204` |

## Events: WebSocket `GET /ws/events?token=…&since=<seq>`

One connection for everything that changes on the PC while the app is open. Every message has a growing `seq`; reconnect with the last one received. Phone → bridge: `{"type":"watch","topics":["status","media"]}` chooses the live topics (none at the start).

```json
{"type":"hello","seq":812,"unread":3,"chats":[Chat, …],"status":{…},"media":{…},"volume":64}
{"type":"chat","seq":813,"chat":Chat}
{"type":"notification","seq":814,"notification":Notification,"unread":4}
{"type":"notification_withdrawn","seq":815,"id":"…","unread":3}
{"type":"read","seq":816,"ids":["…"],"unread":2}
{"type":"delivery","seq":817,"id":"<deliveryId>","clientId":"…","chatId":"…","state":"delivered","text":null}
{"type":"status","seq":818,"status":{…as GET /status…}}
{"type":"media","seq":819,"media":{…as GET /media, or null…},"volume":64}
{"type":"voices","seq":820,"install":{…as in GET /voices…}}
{"type":"notice","seq":821,"code":"audio","text":"Non riesco a catturare l'audio del PC."}
{"type":"reset"}
```

- `hello` carries the open chats and the present state of the PC. `reset`: too much was missed, reload the lists.
- `delivery.state`: `sent` → `delivered` → `working` → `answered`; or `uncertain` (no proof after 30 s) or `failed`, both with a sentence for the user in `text`.
- `status` arrives every 2 s and `media` at every change, only while watched.

## Calls with Claude: WebSocket `GET /ws/call?token=…`

One connection is one call: a single Claude keeps running on the PC from the first word to the last. Claude's answers arrive one sentence at a time, ready to be spoken.

Phone → bridge:

```json
{"type":"hello","v":2,"callId":"<guid>","mode":"pc","lastSeq":0,"model":"smart","voice":null,"context":Context}
{"type":"say","id":"<guid>","text":"Come va il rendering?","context":Context}
{"type":"interrupt"}
{"type":"permission_response","id":"…","allow":true}
{"type":"phone_result","id":"…","ok":true,"result":{…}}
{"type":"phone_result","id":"…","ok":false,"error":"not_authorized"}
{"type":"bye"}
```

`error`: `not_authorized` (the permission is off on the phone), `not_found`, `invalid` or `failed`.

- `hello` is the first message. The same `callId` within 60 s of a drop continues the call: the bridge repeats every message after `lastSeq`.
- `mode`: `pc` (Claude sees and uses the PC), `phone` (Claude sees the iPhone and guides), `briefing` (the morning call: Claude speaks first).
- `model`: `smart` (understands better) or `fast`. The bridge remembers the last choice and keeps that Claude warm while the phone is connected to `/ws/events`.
- `voice`: a voice of `GET /voices`, or `null` when the phone speaks with its own.
- `Context` (only what changed): `{"now":"2026-12-22T10:41:00+01:00","view":"pc","screen":0,"chat":null,"agenda":[{"id":"…","title":"Dentista","start":"2026-12-22T15:00","end":"2026-12-22T15:30","priority":false,"done":false}]}`. `view` is what the user is showing or watching: `pc` (that `screen`), `phone` (the iPhone's screen), `camera` (the iPhone's camera) or `none`; `chat` is the PC chat open on the phone, so that "tell it yes" has a clear target.
- `interrupt`: the user started talking or pressed stop. A `say` during a turn interrupts it too.

Bridge → phone (each with `seq`):

```json
{"type":"ready","seq":1,"resumed":false,"running":false,"starting":true,"approvals":[]}
{"type":"started","seq":2}
{"type":"heard","seq":3,"id":"<id of the say>"}
{"type":"activity","seq":3,"kind":"chats","text":"Leggo le tue chat"}
{"type":"sentence","seq":4,"id":"s7","text":"Rendering ha finito tre versioni della cucina."}
{"type":"audio","seq":5,"id":"s7","rate":24000}
{"type":"no_audio","seq":5,"id":"s7"}
{"type":"permission_request","seq":6,"id":"p2","sentence":"s8","question":"Chiudo Discord, Steam ed Edge?","details":"Stop-Process …","risk":"high","expiresAt":"2026-12-22T09:43:00Z"}
{"type":"permission_resolved","seq":7,"id":"p2","outcome":"allowed"}
{"type":"phone_request","seq":8,"id":"r3","op":"alarm_add","args":{"hour":7,"minute":30,"weekdays":[2,3,4,5,6],"label":"Sveglia"},"expiresAt":"…"}
{"type":"show_chat","seq":9,"chatId":"<guid>","image":"12"}
{"type":"turn_end","seq":10,"outcome":"done","error":null,"text":null}
{"type":"ended","seq":11,"text":"…"}
```

- `ready.starting`: Claude is still being started on the PC (3 to 12 seconds, more if the PC is busy); `started` follows. A `say` can be sent already: it is answered as soon as Claude is there. If Claude cannot start, the `turn_end` of the first `say` tells why.
- `heard`: the `say` arrived; the phone sends it again until then, the bridge ignores repetitions.
- `sentence`: show it and say it. With a PC voice its sound follows as an `audio` message and one **binary** message with the samples (16-bit little-endian, mono, at `rate`: 44,100 with the present voices). Sentences keep their order; the sounds too. `no_audio` instead of `audio`: the voice of the PC failed, the phone says that sentence with its own.
- `activity.kind`: `screen`, `phone`, `chats`, `web`, `files`, `command`, `agenda`, `other`.
- `permission_request`: `question` is written to be read aloud. `risk` is decided by the bridge: `high` needs the button, a spoken yes is not enough. No answer before `expiresAt` means no. With a PC voice the sound of the question arrives as an `audio` message whose `id` is the one in `sentence`.
- `turn_end.outcome`: `done`, `interrupted` or `error`; `error` is `login`, `limit`, `network`, `missing` or `unknown`, with a sentence for the user in `text`.
- `phone_request`: the phone does it and answers within 10 s, at most once per `id`:

| `op` | `args` | `result` |
|---|---|---|
| `agenda_list` | `{"from":"2026-12-22","to":"2026-12-28"}` | `{"events":[{"id","title","start","end","priority","done","notes"}]}` |
| `agenda_add` | `{"title","start":"2026-12-23T15:00","end","priority","notes","reminderMinutes"}` | `{"id":"…"}` |
| `agenda_update` | `{"id", …fields to change…}` | `{}` |
| `agenda_delete` | `{"id"}` | `{}` |
| `alarms_list` | `{}` | `{"alarms":[{"id","hour","minute","weekdays":[2,3],"label","enabled"}]}` (`weekdays`: 1 = Sunday … 7 = Saturday, empty = once) |
| `alarm_add` | `{"hour","minute","weekdays","label"}` | `{"id":"…"}` |
| `alarm_set_enabled` | `{"id","enabled"}` | `{}` |
| `alarm_delete` | `{"id"}` | `{}` |
| `app_open` | `{"section":"claude"|"pc"|"agenda"|"alarms"|"music"|"photos"}` | `{}` |

During a call Claude can, without asking: list, read and search the PC's chats, look at their pictures and at the screens, read files, search the web, read the agenda and the alarms. Everything else goes through `permission_request`.

## Older routes, kept for app 1.0

| Route | Response |
|---|---|
| `GET /sessions?limit=50` | `[{"id":"<guid>","cwd":"C:\\…","title":"…","updatedAt":"…","messageCount":13}]`, newest first |
| `GET /sessions/{id}` | `{"summary":{…},"messages":[{"role":"user"|"assistant","text":"…","timestamp":"…"}]}` · `404` · `400` invalid id |

### Chat — WebSocket `GET /ws/chat?token=…`

Phone → bridge:

```json
{"type":"user_message","text":"Shut down the PC in 5 minutes","sessionId":null,"mode":null,"screen":0,
 "agenda":[{"start":"08:30","end":"09:00","title":"Briefing","priority":false,"done":true}]}
{"type":"stop"}
{"type":"permission_response","id":"<request id>","allow":true}
```

- `sessionId` (optional): continue a session, in its original folder.
- `agenda` (optional): today's appointments, added as context.
- `mode` (optional): `call-pc` or `call-phone` for voice calls (see below); `screen`: the PC screen the user is watching.

Bridge → phone:

```json
{"type":"started","sessionId":"…"}
{"type":"assistant_text","text":"…"}
{"type":"tool_use","name":"Bash","summary":"shutdown /s /t 300"}
{"type":"permission_request","id":"…","toolName":"Bash","summary":"shutdown /s /t 300"}
{"type":"done","sessionId":"…","isError":false}
{"type":"done","sessionId":null,"isError":false,"stopped":true}
{"type":"error","message":"…"}
{"type":"busy"}
```

- One run at a time on the whole PC: another `user_message` during a run gets `busy`. After `done` or `stop`, while Claude is still closing, one `user_message` is kept and starts by itself.
- `isError`: the `assistant_text` before it says in Italian what went wrong.
- `permission_request`: show the `summary` and ask yes or no. No answer within 120 s, or a dropped connection, means no.
- No permission needed: reading and searching files, the screenshots of a call, web search in the briefing, and what Claude Code itself lets through (read-only commands, documentation websites, its own notes and temporary folder, rules in its settings on the PC). Everything else goes through `permission_request`.
- The `summary` of a `permission_request` is never shortened. Tools without a sentence of their own (`Write`, `Edit`, `WebFetch`…) list every input field, one per line: `Write\nfile_path: C:\a.txt\ncontent: …`.

## Media (Windows media controls: Spotify app or Spotify in a browser)

| Route | Body | Response |
|---|---|---|
| `GET /media` | — | `{"title","artist","album","durationMs","positionMs","isPlaying","shuffle","repeat":"off"|"track"|"list","sourceApp","hasArtwork","isAd","artworkId":"3f2a…"|null,"canSeek","canNext","canPrevious","canShuffle","canRepeat"}` · `204` when nothing plays |
| `GET /media/artwork?id=<artworkId>` | — | image (`image/jpeg` or `image/png`), cached with the `id` · `404` |
| `POST /media/{play|pause|toggle|next|previous|shuffle|repeat}` | — | `204` · `404` unknown command |
| `POST /media/seek` | `{"positionMs":63000}` | `204` · `409` when the player cannot seek |
| `POST /media/open` | `{"query":"night owls"}` (up to 100 characters, empty for the home page) | `204`: opens the Spotify search on the PC · `400` |
| `GET /volume` | — | `{"percent":78}` (PC master volume) |
| `POST /volume` | `{"percent":40}` (0–100) | `204` · `400` |
| `GET /settings` | — | `{"adMute":true}` |
| `POST /settings` | `{"adMute":false}` | `{"adMute":false}` |

`hasArtwork` true with `artworkId` null: the song has just changed and its cover is on its way (at most 2 seconds). Keep the old one until the new id arrives.

With `adMute` on, the bridge mutes the app playing a Spotify ad and unmutes it afterwards. Nothing is skipped or reloaded.

## Audio streaming

### WebSocket `GET /ws/audio?token=…&codec=pcm16|aac`

Everything the PC plays, with a short delay. `pcm16` (1.4 Mbit/s) for the home network, `aac` (AAC-LC, 160 kbit/s) for the rest. The sound is not equalized: the app does it.

First message (text), sent again if the format changes: `{"type":"format","codec":"pcm16","sampleRate":44100,"channels":2,"framesPerPacket":882}`. Then **binary** packets, little-endian:

| Offset | Type | Field |
|---|---|---|
| 0 | u8 | version, 1 |
| 1 | u8 | flags: bit 0 something was lost before this packet, bit 1 silence (no payload) |
| 2 | u16 | audio frames in this packet |
| 4 | u32 | packet number |
| 8 | i64 | capture time, milliseconds since the stream began |
| 16 | … | interleaved 16-bit samples, or exactly one AAC frame without its ADTS header |

While the PC is quiet a silence packet leaves every 200 ms: no packet for 2 s means that the link is gone. `{"type":"error","message":"…"}`, then the connection closes, when the audio cannot be captured.

### Older routes

| Route | Response |
|---|---|
| `GET /audio/stream.mp3?token=…` | endless MP3 (`audio/mpeg`, 48 kHz stereo, 192 kbit/s) of everything the PC plays; silence when the PC is quiet so the connection stays up. `503` if audio capture can't start. Typical delay 2–4 s. |
| `GET /audio/eq` | `{"gainsDb":[…10 values],"preset":"flat","bands":[32,64,125,250,500,1000,2000,4000,8000,16000],"presets":["flat","bass","vocal","treble"]}` |
| `POST /audio/eq` | `{"gainsDb":[6,5,4,2,0,0,0,0,0,0],"preset":"bass"}` → `204` · `400` (10 values between -12 and +12 dB) |

This equalizer only affects the MP3. The PC stays awake while someone listens (plus 10 s).

## Voices

The PC can speak Claude's sentences in a call with its own voices. They are one download, made only when the user asks for it in the app.

| Route | Response |
|---|---|
| `GET /voices` | `{"install":{"state":"missing"|"downloading"|"installed"|"failed","done":0,"total":145295768,"error":null},"voices":[{"id":"F1","name":"Donna 1","description":"…","installed":false,"sizeMb":145}]}` |
| `POST /voices/install` | `202`; the progress is in `GET /voices` and in the `voices` events |
| `DELETE /voices` | `204`: removes the download |
| `GET /voices/{id}/sample` | `audio/wav`, one sentence · `404` · `409` not installed · `503` the voice does not answer now |

## Diagnostics

| Route | Response |
|---|---|
| `POST /diagnostics/phone` | the app's own log (JSON lines, at most 2 MB, `Content-Encoding: gzip` accepted) → `204` · `413` · `400` damaged gzip. It stays on this PC, in the bridge's log folder |

## PC screen

| Route | Response |
|---|---|
| `GET /screens` | `[{"index":0,"name":"…","x":0,"y":0,"width":1920,"height":1080,"primary":true}, …]` (physical pixels) |
| `GET /screens/{index}/snapshot.jpg?quality=70&maxWidth=1280` | a JPEG · `404` |

### WebSocket `GET /ws/screen?token=…&screen=0&fps=10&quality=60&maxWidth=1280`

- First message (text): `{"type":"screen","index":0,"width":1920,"height":1080}`.
- Then **binary** messages: a JPEG only when the picture changes (the first one always), at most `fps` per second (1–30), never more than one in flight.
- Unknown or unplugged screen: `{"type":"error","message":"schermo non trovato"}`, then the connection closes.

Phone → bridge (text; `x`, `y` from 0 to 1 on the chosen screen):

```json
{"type":"tap","x":0.5,"y":0.5}
{"type":"doubletap","x":0.5,"y":0.5}
{"type":"rightclick","x":0.5,"y":0.5}
{"type":"down","x":0.1,"y":0.2}  {"type":"move","x":0.3,"y":0.2}  {"type":"up","x":0.3,"y":0.2}
{"type":"scroll","x":0.5,"y":0.5,"dy":-3}
{"type":"text","text":"hello"}
{"type":"key","key":"ctrl+c"}
{"type":"settings","fps":15,"quality":50,"maxWidth":960}
```

Keys: `enter`, `backspace`, `tab`, `escape`, `delete`, arrows `up/down/left/right`, `home`, `end`, `pageup`, `pagedown`, `space`, `f1`…`f12`, letters and digits, with `ctrl+`, `alt+`, `shift+`, `win+`. A held mouse button is released if the connection drops.

### WebSocket `GET /ws/video?token=…&screen=0&codec=h264|jpeg`

The new app sees and uses a monitor through this one: H.264 at full size, made by the graphics card, with a few hundredths of a second of delay. `codec=jpeg` asks for single pictures, for a phone or a PC that cannot do better; the bridge can also decide it by itself. One connection is one monitor, and one monitor has one phone: when another one opens it, the first gets an `error` and the end of the connection.

Bridge → phone, text:

```json
{"type":"video","epoch":1,"codec":"h264","x":-1920,"y":0,"width":1920,"height":1080,"videoWidth":1920,"videoHeight":1080}
{"type":"state","state":"ok"}
{"type":"cursor","x":812,"y":440,"visible":true}
{"type":"cursorShape","id":3,"w":32,"h":32,"hotX":0,"hotY":0,"rgba":"<base64>"}
{"type":"cursorShape","id":3}
{"type":"pong","t":123456.7,"kbps":8000,"rtt":6,"queue":0}
{"type":"error","message":"…"}
```

- `video` comes before the first picture and again when the size, the monitor or the codec changes (`epoch` grows). `x`, `y`, `width`, `height` are the monitor in pixels.
- `state`: `ok`, `locked` (the PC shows the lock screen or a Windows confirmation: it cannot be seen or used from here), `elevated` (the program in front runs as administrator and ignores the input), `missing` (the monitor is not there) or `retry`. A monitor that stays off arrives as single pictures.
- The pointer is not in the picture: `cursor` is its hot spot in pixels of this monitor. A shape is sent once, later only its `id`.

Bridge → phone, **binary**, little-endian:

| Offset | Type | Field |
|---|---|---|
| 0 | u8 | 1 H.264 (Annex B), 2 JPEG |
| 1 | u8 | bit 0: key picture |
| 2 | u16 | epoch |
| 4 | u32 | picture number |
| 8 | i64 | capture time, microseconds of the PC's clock |
| 16 | … | the picture |

Phone → bridge, text:

```json
{"type":"ack","seq":41}
{"type":"refresh"}
{"type":"ping","t":123456.7}
{"type":"move","x":0.42,"y":0.5}
{"type":"button","button":"left","down":true}
{"type":"wheel","dx":0,"dy":-34}
{"type":"text","erase":2,"text":"ciao"}
{"type":"key","key":"ctrl+shift+left","count":1}
```

- `ack` after every picture shown: the bridge sends less when they are late. `refresh` asks for a key picture.
- `ping` is answered at once with `pong`. While the user touches the screen the app sends one every 30 ms: a radio at rest delivers what arrives with twice the delay.
- On a slow network the first picture of a page that changes at once is coarse, and the next ones sharpen it within a few tenths of a second.
- `move`: from 0 to 1 on this monitor. The phone decides where the pointer is while a finger moves it. `button`: `left`, `right`, `middle`.
- `wheel`: 1/120 of a notch (**not** the notches of `/ws/screen`), positive up and right.
- `text` writes text as it is, after pressing Backspace `erase` times. A new line in it never presses Enter: Enter is `{"type":"key","key":"enter"}`, sent only when the user presses it. `key`: the names of `/ws/screen`, plus `insert`, `printscreen`, `menu`, `capslock`, `plus`, `minus`, `comma`, `period`, `mute`, `volumeup`, `volumedown`, `playpause`, `next`, `previous`, and `ctrl`, `alt`, `shift`, `win` alone. `count` from 1 to 50.
- When the connection ends the bridge releases every button and key it had pressed. The PC's display wakes up when a phone starts to watch and stays on meanwhile.

## Voice calls of app 1.0 (the new app uses `/ws/call`)

- Same `/ws/chat`, with `"mode":"call-pc"` or `"mode":"call-phone"` in `user_message`.
- **call-pc:** short spoken answers; Claude looks at the PC screen on its own and asks permission to click, type, press keys or scroll. The `permission_request` summary says exactly what (e.g. `Clic sinistro a 640,360 sullo schermo 1`); the app shows it, asks a short question aloud and turns the spoken yes/no into `permission_response`.
- **call-phone:** Claude sees the latest iPhone picture and guides by voice. The app sends pictures of the iPhone's screen or camera with `POST /phone/frame?source=screen|camera` (`Content-Type: image/jpeg`, max 2 MB, `Authorization` header): `204` · `413` too large · `415` not JPEG. About 1 picture per second, ~800 px wide.
