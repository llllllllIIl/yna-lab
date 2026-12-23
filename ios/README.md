# YNA Lab — iPhone app

SwiftUI project (iOS 26) generated with XcodeGen from `project.yml`. It is built on GitHub Actions
(`.github/workflows/ios.yml`): simulator tests, then an unsigned `YNALab.ipa` to install with AltStore or
Sideloadly using your own Apple ID. See `docs/app-guide.md`.

- `YNALab/Core` — logic: PC bridge, agenda, alarms, audio, screen, call.
- `YNALab/Features` — screens (thin; change the look here and in `DesignSystem`).
- `YNALab/DesignSystem` — colours, type, keys, rulers, motion.
- `YNALabScreen` — screen-recording extension (Claude sees the iPhone during a call).

The app's interface is in Italian.
