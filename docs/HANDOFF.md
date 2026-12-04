# iOS 15 player development handoff

## Current target

Repository: `xiaobei206/beixiaoguo-ios-15.0`  
Branch: `main`  
Baseline commit before this change: `d9256cc167de7292c005c8f6d35fc0a9d8c369a6`  
Minimum deployment target: iOS 15.0  
Reference implementation: `xiaobei206/kaixinguo-android`, especially `app/src/main/kotlin/com/kadaliao/kaixinguo/ui/PlayerScreen.kt`.

Read `docs/PLAYER-INTERACTION-ANDROID-PORT.md` for the full control/gesture contract.

## This change

- Replace the `AVPlayerViewController` native-control hierarchy with an `AVPlayerLayer` video surface and a single SwiftUI control layer.
- Keep the existing `AVPlayer`, stream loader, CENC/Range/HLS playback, progress persistence, SDK behavior, and PlayerManager-owned speed logic.
- Add an Android-style top bar, true AirPlay route picker and separate local TV handoff button.
- Put the dedicated PiP button at the upper left directly below episode number/title, with a 44 pt target; no permanent clock/battery reveal capsule.
- Keep the centered clock/battery capsule in landscape only while controls are visible; battery icon thresholds are >=50% white, 21–49% yellow, <=20% red.
- Add custom 10-second controls, timeline, center play/pause, 3-second auto-hide, directional swipes, brightness/seek gestures, season/episode drawer, More menu, diagnostics and danmaku switches, sleep timer, favorite, details return and GitHub release checking.
- Expose current episodes/season context from PlayerManager so the drawer can select episodes and seasons without rebuilding playback internals.
- Update the current canvas/tap notes and README to state the new control-layer contract.

## Guardrails

- Do not add `AVPlayerViewController` native playback controls back under the SwiftUI controls.
- Do not merge system AirPlay and local TV handoff into one button or one action.
- Do not move the PiP button to the lower-right or inside the More menu.
- Do not add an iOS 16-only SwiftUI API; the iOS 15.0 target is required.
- This is not a formal release commit. Do not add the `publish-release` commit-message marker or bump release assets until CI and real-device interaction are reviewed.

## Verification still required

1. GitHub Actions must pass Core tests, the iOS 15 simulator build, device archive and unsigned IPA packaging.
2. Verify custom PiP on iOS 15.6 and 16.1 devices.
3. Verify controls and safe-area layout in portrait/landscape, especially the floating PiP button under metadata, top actions, and centered landscape pill.
4. Verify AirPlay and local TV handoff independently.
5. Verify custom timeline scrubbing, play/pause, ±10 seconds, gestures, season switching, episode selection, diagnostics toggle and sleep timer.
6. No CI result substitutes for the above real-device checks.

## Static CI guardrails

The iOS compatibility script was updated with the custom player: it now requires AVPlayerLayer, the real AVPictureInPictureController and AVRoutePickerView, the upper-left floating PiP affordance, portrait episode drawer, More-menu toggles and the agreed battery thresholds. It explicitly rejects AVPlayerViewController and native playback controls, and no longer requires a tappable permanent clock/battery capsule.

## Follow-up correction

- The toolbar is explicitly framed to the full video area with top alignment; the PiP affordance stays under the metadata and is not vertically centered with the video.
- Episode-grid rows use an identifiable wrapper rather than a tuple-member key path, reducing SwiftUI generic/key-path compatibility risk.
- The static guard checks this new top-edge layout, not the previous `return ZStack(alignment: .top)` implementation.

## CI guardrail fix

- The top-row lock action passes the current landscape state to the shared dual-lock handler instead of a hard-coded value; this satisfies the static regression guard and keeps the helper generic.
