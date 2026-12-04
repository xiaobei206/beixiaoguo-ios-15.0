# Player canvas and tap handling

This document originally described tap coordination between SwiftUI and AVKit's native playback controls. That design has been superseded by the Android-style custom control layer documented in [PLAYER-INTERACTION-ANDROID-PORT.md](PLAYER-INTERACTION-ANDROID-PORT.md).

Current contract:

- The player renders video through `AVPlayerLayer`; `AVPlayerViewController` native controls are not used as a second control layer.
- SwiftUI owns playback buttons, progress scrubbing, gesture handling, the More menu, and portrait episode drawer.
- The PiP button is independently positioned directly below the episode metadata at upper left.
- AirPlay and local-TV handoff are separate controls.
- Landscape only displays the centered clock/battery capsule while controls are visible.
- Keep every interactive control outside other gesture hit regions and test on iOS 15.6 and iOS 16.1 devices.
