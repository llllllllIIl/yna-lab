<p align="center">
  <img src="docs/assets/banner.png" alt="YNA Lab" width="100%">
</p>

<p align="center">
  <a href="https://github.com/llllllllIIl/yna-lab/actions/workflows/ios.yml"><img alt="iPhone app" src="https://github.com/llllllllIIl/yna-lab/actions/workflows/ios.yml/badge.svg"></a>
  <a href="https://github.com/llllllllIIl/yna-lab/actions/workflows/bridge.yml"><img alt="PC bridge" src="https://github.com/llllllllIIl/yna-lab/actions/workflows/bridge.yml/badge.svg"></a>
  <img alt="iOS 26" src="https://img.shields.io/badge/iOS-26-1278FF?logo=apple&logoColor=white">
  <img alt="SwiftUI" src="https://img.shields.io/badge/app-SwiftUI-1278FF?logo=swift&logoColor=white">
  <img alt=".NET 10" src="https://img.shields.io/badge/PC-.NET%2010-1278FF?logo=dotnet&logoColor=white">
  <img alt="Claude" src="https://img.shields.io/badge/chat-Claude-1278FF">
  <a href="https://github.com/llllllllIIl/yna-lab/releases/latest"><img alt="Download" src="https://img.shields.io/badge/download-YNALab.ipa-1278FF"></a>
</p>

<p align="center"><b>Your iPhone as a remote for your PC.</b><br>
Call Claude and let it use the computer, answer the chats it has open there, see and use the PC's screen,<br>
hear the PC's music, and wake up with an alarm that rings like a phone call.</p>

---

<p align="center">
  <a href="docs/screenshots/claude.webp"><img src="docs/screenshots/claude.webp" width="23%" alt="Claude: a call to the PC, a call from the phone, and the chats open on the PC"></a>
  <a href="docs/screenshots/call.webp"><img src="docs/screenshots/call.webp" width="23%" alt="A call with Claude, with the pictures of a chat"></a>
  <a href="docs/screenshots/pc.webp"><img src="docs/screenshots/pc.webp" width="23%" alt="PC: live monitors, load, lock, sleep and shut down"></a>
  <a href="docs/screenshots/screen.webp"><img src="docs/screenshots/screen.webp" width="23%" alt="The PC used from the phone, with trackpad and keys"></a>
</p>
<p align="center">
  <a href="docs/screenshots/agenda.webp"><img src="docs/screenshots/agenda.webp" width="23%" alt="Agenda: the day, with the free time"></a>
  <a href="docs/screenshots/alarms.webp"><img src="docs/screenshots/alarms.webp" width="23%" alt="Alarms that ring like a call"></a>
  <a href="docs/screenshots/music.webp"><img src="docs/screenshots/music.webp" width="23%" alt="Music: remote for the PC's Spotify"></a>
  <a href="docs/screenshots/photos.webp"><img src="docs/screenshots/photos.webp" width="23%" alt="Photos: keep or delete with a swipe"></a>
</p>

<p align="center"><sub>The app in the iPhone simulator, with a pretend PC and made-up data. The interface is in Italian.</sub></p>

## Features

| | |
|---|---|
| **Claude** | All the Claude chats of the PC, with their pictures. When one **has something to show you or asks a question** you get a notice, and you answer from the phone. |
| **Calls** | Talk to Claude and hear the answer in a natural voice; interrupt it whenever you like. **Your own photo is the avatar and its mouth moves** (it stays on the phone). On the PC Claude sees the screen, uses it, and reads and answers your other chats; from the phone it sees the iPhone's screen or camera. It can also add appointments and set alarms. Before clicking, typing, running a command or changing a file it waits for your **"yes"** ([exceptions](#how-it-works)). |
| **PC** | The PC's screen as **live video, used with one finger like a trackpad**: click, drag, scroll, zoom, type, both monitors. Status, lock, sleep, and a shutdown you can still cancel. |
| **Agenda** | The day on a timeline. Write "dentist Thursday at 3 pm" (in Italian) and it understands; repeated appointments, reminders, the iPhone's calendars beside yours. |
| **Alarms** | System alarms (AlarmKit) that ring like a call, also in silent mode. **Answer** and Claude tells you the day and yesterday's chats. |
| **Music** | Remote for the PC's Spotify (app or browser), the **PC's sound on the phone** also with the screen off, an **equalizer you bend with a finger**, ads muted. |
| **Photos** | Tidy the camera roll one photo at a time: left to delete, right to keep, undo, and a bin you empty once. |

## Requirements

- An iPhone on **iOS 26**, a free Apple ID (sideloading with AltStore).
- A Windows 10/11 PC with **.NET 10** and **ffmpeg**.
- A **Claude subscription** (Pro or Max): chats and calls go through Claude Code on your PC, signed in with your Claude account. No API key, no extra cost.

## Design

Blue neon at night: tubes of light, rulers and thin lines on dark blue, drawn in code, with haptics that follow the finger.
Text grows with the size chosen in iOS, and everything has a name for VoiceOver.

## How it works

```mermaid
flowchart LR
    subgraph iPhone["📱 iPhone · YNA Lab app"]
        T[Claude's chats]
        C[Call]
        S[PC screen]
        M[Music + equalizer]
        A[Agenda · Alarms]
    end
    subgraph PC["💻 PC · YNA Lab Bridge"]
        B[(.NET bridge)]
        CC[Claude Code]
        V[Natural voice]
        W[Windows: screen, mouse, sound, Spotify]
    end
    T -- "chats, pictures, answers" --- B
    C -- "what you say · its voice · permissions" --- B
    S -- "H.264 video · touches" --- B
    M -- "PCM or AAC" --- B
    B -- "sessions · tools · permissions" --- CC
    B --- V
    B --- W
```

- **PC bridge** (`bridge/`): a windowless .NET program that starts with Windows. It only accepts the home network and Tailscale, and only phones paired with a one-time code.
- **The app finds the PC by itself**: the home network, the iPhone's hotspot or Tailscale, whichever is fastest at that moment.
- **Claude Code** runs on the PC with your Claude subscription.
  - **Without asking** it can read and search files, take screenshots, read your agenda and alarms and search the web. Claude Code's own rules also let through read-only commands (such as `ls`), a set of documentation websites, its own notes and temporary folder, and whatever you already allowed in its settings on the PC.
  - **Clicks, keys, typing, scrolling, any other command and file changes wait for your spoken yes.** The question is short ("Can I type some text?"); the phone's screen shows the request in full: the point to click, the whole text or command, the file and its new content.
  - The answer must be all yes ("yes", "yes, go ahead"). After a question or an unclear answer the app asks once more, then it means no; so does no answer within 2 minutes.
    What could do real damage needs the button on the screen: a spoken yes is not enough.
- **Speech**: what you say becomes text on the iPhone. The answer is spoken by a voice that runs on the PC ([Supertonic](https://github.com/supertone-inc/supertonic), downloaded once if you want it) or by one of the iPhone's.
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

The app is built and its unit tests run on every push that touches it (`.github/workflows/ios.yml`). The gestures and a picture of every screen on three sizes of iPhone, all against a pretend PC (`ios/Demo`), run on request (`.github/workflows/screens.yml`).
From `main` each build becomes a release, and AltStore offers it as an update.

**Use of AI:** I built this project with Claude Code. I decided what it should do; the AI wrote much of the code, the tests and these docs.

| Folder | Contents |
|---|---|
| [`bridge/`](bridge) | PC bridge in C#/.NET 10: API, WebSockets, Claude Code, voice, screen, sound, Spotify |
| [`ios/`](ios) | SwiftUI app: `Core/` logic, `Features/` screens, `DesignSystem/` light, keys and type; `Demo/` the pretend PC |
| [`docs/api.md`](docs/api.md) | Contract between app and bridge |

