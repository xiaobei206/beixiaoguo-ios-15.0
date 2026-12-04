# Player canvas-tap handling

## Goal

A single tap on the video surface should reveal both AVKit's native playback controls and Beixiaoguo's SwiftUI toolbar. The app toolbar must still auto-hide during ordinary playback; no persistent buttons are added.

## Why v1.0.17 was not accepted

The v1.0.17 UIKit tap recognizer attached to `AVPlayerViewController.view` did not reveal the SwiftUI toolbar on the user's device: AVKit's native controls appeared, while the app toolbar remained hidden. The user confirmed that this was a complete no-change result.

The previous recognizer also filtered touches by walking every ancestor and rejecting any `UIControl`. That heuristic was too broad for an AVKit-owned view hierarchy and was not validated on device.

## v1.0.18 implementation

- Keep `AVPlayerViewController` as the sole playback controller.
- Remove the custom UIKit `UITapGestureRecognizer` and its delegate from the controller view hierarchy.
- Attach SwiftUI `simultaneousGesture(TapGesture(), including: .all)` to the enclosing player surface. The goal is to observe the same tap at the SwiftUI container level while AVKit's child controls continue handling their own gestures.
- Keep the app toolbar in its existing top band below AVKit's controls: 82 pt clearance in portrait and 42 pt in landscape, with existing safe-area insets.
- Preserve the existing three-second auto-hide behavior. Do not add persistent controls.

## Scope protection

No changes to AVPlayerItem creation/replacement, source selection, HLS, Range/CENC, episode switching, progress persistence, danmaku, TV handoff, or playback-rate synchronization. This change does not address the separate playback-speed issue.

## Verification

CI can verify compilation, tests, simulator build, device archive, and IPA packaging. It cannot verify simultaneous gesture recognition on a physical device.

Device acceptance remains required on iOS 15.6 and iOS 16.1:
1. Start playback and allow both control layers to disappear.
2. Tap the video surface once; verify native AVKit controls and the SwiftUI toolbar appear together.
3. Verify the app toolbar hides again after three seconds of uninterrupted playback.
4. Verify native play/pause, timeline scrubbing, AirPlay, PiP, and every app toolbar action still work.
