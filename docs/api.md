# YNA Lab Bridge — API

Base URL: `http://<PC address or Tailscale name>:8765`. JSON uses camelCase.

## Access

- Only requests from the local network (10/8, 172.16/12, 192.168/16, 169.254/16), Tailscale (100.64/10, fd7a:115c:a1e0::/48) and the PC itself are accepted; anything else gets `403`.
- The `Host` header must be an IP address, `localhost`, a single-label name or `*.ts.net` (DNS-rebinding protection).
- Every route except `GET /health` and `POST /pair` needs the device token: `Authorization: Bearer <token>` or `?token=<token>` (for WebSockets and the audio stream). Missing or invalid token: `401 {"error":"non abbinato"}`.

## Pairing

| Route | Body | Response |
|---|---|---|
| `GET /health` | — | `{"name":"YNA Lab","version":"0.1.0+…","hostname":"…"}` |
| `POST /pair` | `{"code":"123456","deviceName":"iPhone"}` | `200 {"token":"…"}` · `401 {"error":"codice errato"}` · `429` after 5 wrong codes (locked for 5 minutes) |
| `GET /pairing` | — | HTML page with the 6-digit code. **Only from the PC itself** with a `localhost` host. The code changes after every successful pairing. |

Store the token in the iPhone Keychain. It does not expire.

## PC status and actions

| Route | Body | Response |
|---|---|---|
| `GET /status` | — | `{"hostname":"…","cpu":25.5,"ram":82,"gpu":2.3,"streaming":false,"shutdownAt":null}` (`gpu` may be `null`; `shutdownAt` is ISO-8601 while a shutdown is scheduled) |
| `POST /actions/lock` | — | `204` |
| `POST /actions/sleep` | — | `204` |
| `POST /actions/shutdown` | `{"delayMinutes":5}` (0–120) | `204` · `400` out of range |
| `POST /actions/cancel-shutdown` | — | `204` |

Latency is measured by the phone (round trip of `/health`).

## Claude Code session history

| Route | Response |
|---|---|
| `GET /sessions?limit=50` | `[{"id":"<guid>","cwd":"C:\\…","title":"…","updatedAt":"…","messageCount":13}]`, newest first |
| `GET /sessions/{id}` | `{"summary":{…},"messages":[{"role":"user"|"assistant","text":"…","timestamp":"…"}]}` · `404` · `400` invalid id |

## Chat — WebSocket `GET /ws/chat?token=…`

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

- One run at a time on the whole PC: another `user_message` during a run gets `busy`.
- `permission_request`: show the `summary` and ask yes or no. No answer within 120 s, or a dropped connection, means no.
- No permission needed: reading and searching files, the screenshots of a call, web search in the briefing, and what Claude Code itself lets through (read-only commands, documentation websites, its own notes, rules in its settings on the PC). Everything else goes through `permission_request`.
- The `summary` of a `permission_request` is never shortened. Tools without a sentence of their own (`Write`, `Edit`, `WebFetch`…) list every input field, one per line: `Write\nfile_path: C:\a.txt\ncontent: …`.

## Media (Windows media controls: Spotify app or Spotify in a browser)

| Route | Body | Response |
|---|---|---|
| `GET /media` | — | `{"title","artist","album","durationMs","positionMs","isPlaying","shuffle","repeat":"off"|"track"|"list","sourceApp","hasArtwork","isAd"}` · `204` when nothing plays |
| `GET /media/artwork` | — | image (`image/jpeg` or `image/png`) · `404` |
| `POST /media/{play|pause|toggle|next|previous|shuffle|repeat}` | — | `204` · `404` unknown command |
| `GET /volume` | — | `{"percent":78}` (PC master volume) |
| `POST /volume` | `{"percent":40}` (0–100) | `204` · `400` |
| `GET /settings` | — | `{"adMute":true}` |
| `POST /settings` | `{"adMute":false}` | `{"adMute":false}` |

With `adMute` on, the bridge mutes the app playing a Spotify ad and unmutes it afterwards. Nothing is skipped or reloaded.

## Audio streaming

| Route | Response |
|---|---|
| `GET /audio/stream.mp3?token=…` | endless MP3 (`audio/mpeg`, 48 kHz stereo, 192 kbit/s) of everything the PC plays; silence when the PC is quiet so the connection stays up. `503` if audio capture can't start. Typical delay 2–4 s. |
| `GET /audio/eq` | `{"gainsDb":[…10 values],"preset":"flat","bands":[32,64,125,250,500,1000,2000,4000,8000,16000],"presets":["flat","bass","vocal","treble"]}` |
| `POST /audio/eq` | `{"gainsDb":[6,5,4,2,0,0,0,0,0,0],"preset":"bass"}` → `204` · `400` (10 values between -12 and +12 dB) |

The equalizer only affects what reaches the phone, immediately. The PC stays awake while someone listens (plus 10 s).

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

## Voice calls

- Same `/ws/chat`, with `"mode":"call-pc"` or `"mode":"call-phone"` in `user_message`.
- **call-pc:** short spoken answers; Claude looks at the PC screen on its own and asks permission to click, type, press keys or scroll. The `permission_request` summary says exactly what (e.g. `Clic sinistro a 640,360 sullo schermo 1`); the app shows it, asks a short question aloud and turns the spoken yes/no into `permission_response`.
- **call-phone:** Claude sees the latest iPhone picture and guides by voice. The app's screen-recording extension sends pictures with `POST /phone/frame` (`Content-Type: image/jpeg`, max 2 MB, `Authorization` header): `204` · `413` too large · `415` not JPEG. About 1 picture per second, ~800 px wide.
