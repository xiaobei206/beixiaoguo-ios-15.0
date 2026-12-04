# Player controls and tap handling

## Persistent SwiftUI reveal affordance (v1.0.20)

- Keep the time/battery capsule visible at the top center while the player screen is open, even after the app toolbar auto-hides.
- Portrait placement is immediately below the TrueDepth safe-area region; landscape placement remains top-center.
- The capsule is a real SwiftUI `Button` with its own compact hit target. Tapping it calls `revealControls()` and only shows the Beixiaoguo toolbar.
- Do not attach a parent-level gesture or a custom recognizer to the video surface or the `AVPlayerViewController` hierarchy.
- The rest of the app toolbar continues using its existing three-second auto-hide behavior.

## AVKit native playback speed synchronization (v1.0.20)

- iOS 16+ AVKit exposes native playback speed selection through `AVPlayerViewController.speeds` / `selectedSpeed`; the selected speed is represented by the associated `AVPlayer.defaultRate`.
- The previous implementation only stored the app's `PlayerManager.speed` and reapplied it to `AVPlayer.rate` when playback entered `.playing`. That could overwrite a rate selected by AVKit because the app did not import the native `defaultRate` selection.
- `PlayerManager` now observes `defaultRate` on iOS 16+, syncs native selections into `speed`, and writes app-menu selections back to `defaultRate`. Resuming through `play()` then honors the native/default rate.
- iOS 15 keeps the existing `playImmediately(atRate:)` fallback because the AVKit native speed-selection API is not available there.
- Do not unconditionally write the stale app speed into the player from the iOS 16+ `.playing` observer.

## Safety boundary

The v1.0.17 UIKit recognizer and v1.0.18 full-surface SwiftUI `simultaneousGesture(including: .all)` are both removed. The clock/battery button is the sole always-visible app control and is spatially separate from AVKit's native transport controls.

## Verification

CI checks the static guardrails, Core tests, iOS 15.0 simulator build, device archive, and unsigned IPA package. Physical-device acceptance remains required:
1. With the app toolbar hidden, the clock/battery capsule remains visible in portrait and landscape.
2. One tap on the capsule shows the SwiftUI toolbar; its existing auto-hide still works.
3. Single taps on native play/pause and timeline controls continue to work.
4. On iOS 16+, choose a native AVKit speed while playing, pause/resume through the native button, and verify the actual rate and SwiftUI speed label stay in sync.
5. Change speed from the SwiftUI menu and verify the native AVKit selected-speed state follows.
6. On iOS 15, confirm the existing SwiftUI speed menu and native pause/resume fallback remain functional.
