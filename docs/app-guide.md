# YNA Lab — installing the iPhone app (with automatic refresh)

The app is not on the App Store: you install it yourself with your free Apple ID. Apple makes it last 7 days;
**AltStore** refreshes it on its own whenever the phone and the PC are on the same Wi-Fi and AltServer is running on the PC.

You need: the cable, your Apple ID, 20–30 minutes the first time.

## 1. On the PC: iTunes and iCloud (from Apple's website, NOT the Microsoft Store)

AltServer only works with the "classic" versions:

- iTunes for Windows 64-bit: <https://www.apple.com/itunes/download/win64>
- iCloud for Windows (non-Store version): search <https://support.apple.com> for the direct iCloud for Windows download.

If you already installed them from the Microsoft Store, uninstall those first.

## 2. On the PC: AltServer

1. Download **AltServer for Windows** from <https://altstore.io> and install it.
2. Run it: a diamond icon appears next to the clock (bottom right).
3. Windows Settings → Apps → Startup → turn on **AltServer**, so it starts by itself like the bridge.

## 3. Connect the iPhone

1. Plug in the iPhone, unlock it and tap **Trust** this computer.
2. Open iTunes, click the phone icon and enable **Sync with this iPhone over Wi-Fi** → Apply.
   (This is what makes refreshing work without the cable.)

## 4. Install AltStore on the phone

1. Click the AltServer icon → **Install AltStore** → pick your iPhone.
2. Enter **your** Apple ID and password yourself (they only go to Apple, to sign the app).
3. iPhone: Settings → General → **VPN & Device Management** → tap your Apple ID → **Trust**.
4. iPhone: Settings → Privacy & Security → **Developer Mode** → turn on and restart.

## 5. Install YNA Lab

1. On the iPhone open in Safari: <https://github.com/llllllllIIl/yna-lab/releases/latest>
2. Tap **YNALab.ipa** and download it (it goes to Files → Downloads).
3. Open **AltStore** → **My Apps** tab → **+** at the top left → choose `YNALab.ipa`.
4. Wait until it finishes: YNA Lab appears on the Home Screen.

For a new version: same steps 1–3 (AltStore updates it and keeps your data).

## 6. First launch

1. Open YNA Lab: it asks for the **PC address** and the **code**.
2. On the PC open <http://localhost:8765/pairing>: the 6-digit code is there.
3. PC address: in PowerShell run `ipconfig` and take the **IPv4 Address** (e.g. `192.168.1.20`).
4. Allow what the iPhone asks: local network, alarms, microphone, speech recognition.

## 7. Automatic refresh (every 7 days)

It happens by itself when:
- the PC is on with AltServer running,
- iPhone and PC are on the same Wi-Fi,
- **Background App Refresh** is on for AltStore on the iPhone.

AltStore → My Apps shows the days left. If it expires, open AltStore near the PC and tap **Refresh All**.

## 8. Away from home (optional): Tailscale

Install **Tailscale** on the PC and the iPhone with the same account. In YNA Lab use the PC's Tailscale name
(e.g. `my-pc`) as the address. Chat, screen and music then work on mobile data too, without exposing the PC to the internet.

## Troubleshooting

- **"PC Offline"**: is the PC on? Is the bridge running (open <http://localhost:8765/health> on the PC)? Same Wi-Fi?
- **The app no longer opens**: 7 days passed without a refresh → AltStore → Refresh All with the PC on.
- **The alarm doesn't ring**: Settings → YNA Lab → Alarms must be allowed.
