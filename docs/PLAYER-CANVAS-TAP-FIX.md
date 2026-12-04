# Player canvas-tap status

## Current decision

Do not install a global SwiftUI or UIKit tap recognizer over the `AVPlayerViewController` view hierarchy. The v1.0.18 `simultaneousGesture(including: .all)` experiment caused the user's native AVKit controls to become unreliable, including the central play/pause control. It is removed in v1.0.19.

The player now leaves all hit testing and gestures to AVKit. The Beixiaoguo SwiftUI toolbar retains its existing presentation and auto-hide rules (including the brief display when playback starts), but a canvas tap is not currently used to reveal it.

## Required behavior (not yet solved)

The desired interaction remains: after both control layers have auto-hidden, one tap on the video canvas should show AVKit's native controls and Beixiaoguo's app toolbar together. No persistent controls should be added; the toolbar must remain in its current separate top band below AVKit's controls.

## Why prior approaches were rejected

- v1.0.17's UIKit observer on `AVPlayerViewController.view` did not reveal the app toolbar on the user's device, although native controls still appeared.
- v1.0.18's SwiftUI `simultaneousGesture(including: .all)` reached AVKit child views and caused native controls to respond unreliably. Do not reintroduce this broad gesture mask.

## Scope protection

No changes to AVPlayerItem creation/replacement, source selection, HLS, Range/CENC, episode switching, progress persistence, danmaku, TV handoff, or playback-rate synchronization.

## Regression acceptance for v1.0.19

1. Native center play/pause must respond reliably to a single tap.
2. Native timeline scrubbing, AirPlay and PiP controls must remain responsive.
3. No parent-level tap recognizer may interfere with AVKit's child controls.
4. The app toolbar retains its previous visibility behavior; simultaneous canvas-tap reveal is explicitly still pending.
