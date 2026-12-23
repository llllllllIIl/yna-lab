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

1. On the iPhone open this link in Safari and choose AltStore:
   <https://altstore.io/source/raw.githubusercontent.com/llllllllIIl/yna-lab/altstore/apps.json>
   (or in AltStore: **Sources** → **+** → paste `https://raw.githubusercontent.com/llllllllIIl/yna-lab/altstore/apps.json`).
2. In the source open **YNA Lab** and tap **Get**.
3. If AltStore asks about **app extensions**, choose **Keep**: without the extension Claude cannot see the iPhone's screen.

New versions then appear in AltStore under **My Apps** → **Update**, and in YNA Lab's settings.

**Already have YNA Lab from a downloaded `.ipa`?** Do not delete it: add the source and install over it once.
Appointments, alarms and the pairing stay.

## 6. First launch

1. On the PC open <http://localhost:8765/pairing>.
2. Open YNA Lab, turn on the camera and frame the code. You can also type the PC's address and the 6 digits under the code.
3. Allow the **local network** when the iPhone asks: without it the app cannot reach the PC.

The other permissions are asked when they are needed; Settings → Permissions in the app shows them all.

## 7. Automatic refresh (every 7 days)

It happens by itself when:
- the PC is on with AltServer running,
- iPhone and PC are on the same Wi-Fi,
- **Background App Refresh** is on for AltStore on the iPhone.

AltStore → My Apps shows the days left. If it expires, open AltStore near the PC and tap **Refresh All**.

## 8. Away from home (optional): Tailscale

Install **Tailscale** on the PC and the iPhone with the same account. YNA Lab learns the PC's Tailscale address by itself
the next time it connects at home; away from home everything works on mobile data too, without exposing the PC to the internet.

- In the Tailscale app on the iPhone turn on **VPN On Demand**, so that it is on when you need it.
- PC connected to the iPhone's hotspot: with a **USB cable** some iPhones do not let the two see each other. Use the hotspot over Wi-Fi, or Tailscale.

## Troubleshooting

- **The PC does not answer**: is it on? Is the bridge running (open <http://localhost:8765/health> on the PC)? Same Wi-Fi?
- **The app no longer opens**: 7 days passed without a refresh → AltStore → Refresh All with the PC on.
- **The alarm doesn't ring**: Settings → Permissions in the app says whether alarms are allowed.
- **Claude's voice sounds robotic**: Settings → Voice → download the natural voices (on the PC).
- **Anything else**: Settings → About → **Send to the PC** puts the app's log in `C:\Users\<you>\YnaLab\logs`.
