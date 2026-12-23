<p align="center">
  <img src="docs/assets/banner.png" alt="YNA Lab" width="100%">
</p>

<p align="center">
  <a href="https://github.com/llllllllIIl/yna-lab/actions/workflows/ios.yml"><img alt="iPhone app" src="https://github.com/llllllllIIl/yna-lab/actions/workflows/ios.yml/badge.svg"></a>
  <a href="https://github.com/llllllllIIl/yna-lab/actions/workflows/bridge.yml"><img alt="PC bridge" src="https://github.com/llllllllIIl/yna-lab/actions/workflows/bridge.yml/badge.svg"></a>
  <img alt="iOS 26" src="https://img.shields.io/badge/iOS-26-00D2FF?logo=apple&logoColor=white">
  <img alt="SwiftUI" src="https://img.shields.io/badge/SwiftUI-Swift%206-8B5CF6?logo=swift&logoColor=white">
  <img alt=".NET 10" src="https://img.shields.io/badge/PC-.NET%2010-00D2FF?logo=dotnet&logoColor=white">
  <img alt="Claude" src="https://img.shields.io/badge/chat-Claude-8B5CF6">
  <a href="https://github.com/llllllllIIl/yna-lab/releases/latest"><img alt="Download" src="https://img.shields.io/badge/download-YNALab.ipa-00D2FF"></a>
</p>

<p align="center"><b>Your iPhone as a remote for your PC.</b><br>
Agenda, alarms that ring like a phone call, your computer's Spotify in your pocket, your PC screen on your phone,<br>
and a voice call with Claude that sees the screen and uses it for you.</p>

---

<p align="center">
  <a href="docs/screenshots/calls.webp"><img src="docs/screenshots/calls.webp" width="18%" alt="Calls: call Claude on the PC or from the phone"></a>
  <a href="docs/screenshots/pc.webp"><img src="docs/screenshots/pc.webp" width="18%" alt="PC: status, live screen and actions"></a>
  <a href="docs/screenshots/screen.webp"><img src="docs/screenshots/screen.webp" width="18%" alt="The PC's screen used from the phone, with the trackpad"></a>
  <a href="docs/screenshots/music.webp"><img src="docs/screenshots/music.webp" width="18%" alt="Music: remote for the PC's Spotify"></a>
  <a href="docs/screenshots/alarms.webp"><img src="docs/screenshots/alarms.webp" width="18%" alt="Alarms that ring like a call"></a>
</p>

<p align="center"><sub>The app in the iPhone simulator, with a pretend PC and made-up data. The interface is in Italian.</sub></p>

## Features

| | |
|---|---|
| **PC** | Live PC status (CPU, RAM, GPU, latency), shut down / lock / sleep in one tap, and your **PC screen on the phone**: tap, drag, scroll, type. Use any desktop app from there, including the Claude desktop app. |
| **Call Claude** | Talk to Claude out loud and hear the answer, with **your own photo as a talking avatar** (it stays on the phone). *PC mode*: Claude sees the screen and clicks for you. *Phone mode*: Claude sees the iPhone (screen recording) and guides you. Claude looks and reads on its own; before clicking, typing, running a command or changing a file it waits for your spoken **"yes"** ([exceptions](#how-it-works)). |
| **Agenda** | Your day on a timeline, priorities, animated check-offs. Claude gets it as context when you call. |
| **Call alarms** | System alarms (AlarmKit) that ring even in silent mode. **Answer** and Claude gives you a morning briefing: today's agenda, a recap of yesterday's Claude chats, or a few headlines. |
| **Photos** | Clean up your camera roll Tinder-style: swipe left to delete, right to keep, undo, and a trash you confirm once. |
| **PC Spotify** | Remote for the PC's Spotify (app or browser), **PC audio streamed to the phone** even with the screen locked, **10-band equalizer**, ads muted. |

## Requirements

- An iPhone on **iOS 26**, a free Apple ID (sideloading with AltStore).
- A Windows 10/11 PC with **.NET 10** and **ffmpeg**.
- A **Claude subscription** (Pro or Max): chat and calls go through Claude Code on your PC, signed in with your Claude account. No API key, no extra cost.

## Design

Native iOS layout with a neon-blue look: navy-black background, electric blue `#22B8FF` accents and glows, thin neon borders, light haptics.

## How it works

```mermaid
flowchart LR
    subgraph iPhone["📱 iPhone · YNA Lab app"]
        A[Agenda · Alarms]
        M[Music + EQ]
        S[PC screen]
        C[Call + avatar]
    end
    subgraph PC["💻 PC · YNA Lab Bridge"]
        B[(.NET bridge)]
        CC[Claude Code]
        W[Windows: screen, mouse, audio, Spotify]
    end
    M -- "MP3 stream" --- B
    S -- "WebSocket JPEG + touches" --- B
    C -- "voice → text → chat" --- B
    B -- "claude -p · MCP permissions" --- CC
    CC -- "screenshot · click · keys" --- B
    B --- W
```

- **PC bridge** (`bridge/`): a windowless .NET program that starts with Windows. It only accepts the home network and Tailscale, and only phones paired with a one-time code.
- **Claude Code** runs on the PC with your Claude subscription.
  - **Without asking** it can read and search files, take screenshots and, in the morning briefing only, search the web. Claude Code's own rules also let through read-only commands (such as `ls`), a set of documentation websites, its own notes, and whatever you already allowed in its settings on the PC.
  - **Clicks, keys, typing, scrolling, any other command and file changes wait for your spoken yes.** The question is short ("Can I type some text?"); the phone's screen shows the request in full: the point to click, the whole text or command, the file and its new content.
  - The answer must be all yes ("yes", "yes, go ahead"). After a question or an unclear answer the app asks once more, then it means no; so does no answer within 2 minutes.
- **iPhone app** (`ios/`): SwiftUI for iOS 26, built here by GitHub Actions and installed with AltStore (free Apple ID, automatic 7-day refresh).

## Setup

1. **PC** — [bridge guide](docs/bridge-guide.md): Claude Code login, `bridge\publish.ps1`, pairing.
2. **iPhone** — [app guide](docs/app-guide.md): iTunes + iCloud + AltServer, then [`YNALab.ipa`](https://github.com/llllllllIIl/yna-lab/releases/latest) with AltStore.
3. **Away from home** — Tailscale on PC and iPhone, no ports opened to the internet.

## Development

```powershell
dotnet test bridge          # bridge: xUnit tests
```

The same tests run on Windows for every push and pull request that touches the bridge (`.github/workflows/bridge.yml`).

The app is built and tested on every push that touches it (`.github/workflows/ios.yml`): XcodeGen → simulator tests → `YNALab.ipa` in the **latest** release.

**Use of AI:** I built this project with Claude Code. I decided what it should do; the AI wrote much of the code, the tests and these docs.

| Folder | Contents |
|---|---|
| [`bridge/`](bridge) | PC bridge in C#/.NET 10: API, WebSockets, Claude Code, screen, audio, Spotify |
| [`ios/`](ios) | SwiftUI app: `Core/` logic, `Features/` screens, `DesignSystem/` style and avatar |
| [`docs/api.md`](docs/api.md) | Contract between app and bridge |

