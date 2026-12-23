# YNA Lab — the PC program ("bridge")

The bridge is the program that stays on in the background on your PC and connects it to the iPhone app:
calls with Claude, shutdown, Spotify, music streaming, the shared screen. It has no window.

You need a **Claude subscription** (Pro or Max): the bridge uses Claude Code signed in with your Claude account.

## 1. Sign in to Claude Code (once)

Install Claude Code (`npm i -g @anthropic-ai/claude-code`), then in **PowerShell**:

```powershell
claude
```

Type `/login`, choose **Claude account with subscription** and finish in the browser. Close with `/exit`.

## 2. Install and start the bridge

From the project folder:

```powershell
powershell -ExecutionPolicy Bypass -File bridge\publish.ps1
```

The script:
- builds the bridge and copies it to `C:\Users\<you>\YnaLab\bridge`;
- makes it start by itself every time you sign in to Windows (no admin rights needed);
- starts it and opens the page with the **pairing code**.

**Windows Firewall:** the first time Windows asks whether to allow "YnaLab.Bridge". Tick **Private networks** only.

## 3. Pair the phone

1. On the PC open `http://localhost:8765/pairing`: it shows a QR code and, under it, 6 digits.
2. Frame the QR code with the YNA Lab app. Without the camera: type the PC's address (`ipconfig` in PowerShell, **IPv4 Address**) and the 6 digits.

The code changes after every pairing and every 10 minutes.

## 4. Away from home (optional): Tailscale

Install **Tailscale** (free) on the PC and the iPhone, sign in with the same account on both. The app finds the
Tailscale address by itself the next time it reaches the PC. No port is opened to the internet.

Tailscale also encrypts the connection. With the home IP it is not encrypted: somebody on the same Wi-Fi could read it
and use the PC. On a network you share with people you do not trust, pair with the Tailscale name and remove the other addresses
in the app (Settings → PC).

## Good to know

- The PC must be on with your user signed in (a locked screen is fine).
- During a call Claude can read files and look at the screen on its own; commands, edits and clicks wait for
  your spoken **yes** (the few exceptions are in the [README](../README.md#how-it-works)). No answer within 2 minutes means no.
- New chats work in the folder `C:\Users\<you>\AssistenteiPhone`.
- Streamed music is the whole PC's sound, with a short delay. The equalizer only changes what the phone plays.
- During Spotify ads the bridge mutes Spotify and unmutes it afterwards (can be turned off in the app).
- Log: `C:\Users\<you>\YnaLab\logs\bridge.log`.

## Uninstall

```powershell
& "$env:USERPROFILE\YnaLab\bridge\YnaLab.Bridge.exe" --uninstall-startup
```

then quit `YnaLab.Bridge` in Task Manager and delete the folder `C:\Users\<you>\YnaLab`.
