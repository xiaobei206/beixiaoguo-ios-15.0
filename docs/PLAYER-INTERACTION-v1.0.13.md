# Player interaction notes · v1.0.13

## Intent

Keep `AVPlayerViewController` as the playback engine and native control owner. The app toolbar is supplementary UI; it must not intercept native playback, timeline, AirPlay or Picture in Picture interactions.

## Interaction changes

- Removed the portrait-only SwiftUI `simultaneousGesture(TapGesture())` from the full player surface.
- Loads the AVKit view hierarchy, then adds a UIKit `UITapGestureRecognizer` to `AVPlayerViewController.contentOverlayView`, Apple’s layer between video content and native playback controls. It uses `cancelsTouchesInView = false`, does not delay touch delivery, and explicitly permits simultaneous recognition with AVKit gestures.
- The recognizer therefore observes video-canvas touches without sitting on the player’s root view or covering native controls. It also defensively ignores touches that resolve to a `UIControl`. A canvas tap reveals the app toolbar while AVKit receives the same tap to reveal its controls.
- The custom toolbar sits below AVKit's top control area: 82 pt of additional clearance in portrait and 42 pt in landscape. Landscape also reserves a 48 pt minimum horizontal inset for device cutouts; actual safe-area insets take precedence when larger.
- Removed the landscape-only always-visible clock/battery pill. Time and battery remain inside the app toolbar and hide with it; they are no longer a separate gesture target.
- The same canvas-tap behavior applies in portrait and landscape. The existing three-second app-toolbar auto-hide, pause behavior, dual-lock behavior, speed selection, TV handoff and danmaku remain unchanged.

## Protected areas

This change does not modify Openhongguo, stream resolution, HTTP Range loading, CENC decryption, AVPlayerItem creation, playback rate recovery, episode switching, progress persistence, or danmaku timing/rendering.

## Manual device verification

Run on iOS 15.6 and iOS 16.1 devices:

1. Portrait: tap the video canvas once. AVKit controls and the app toolbar both appear.
2. Portrait: tap native play/pause, ±10-second controls, timeline, PiP and AirPlay. Each native action must remain responsive.
3. Portrait: tap app speed, rotation, TV handoff and More. All custom actions remain responsive.
4. Landscape: tap the video canvas once. Both control layers appear; no clock/battery pill remains after auto-hide.
5. Landscape: confirm native top controls and the app toolbar occupy separate rows and do not overlap at either device safe edge.
6. While controls are visible, tap native controls and drag the timeline. The app tap recognizer must not steal or cancel these actions.
7. Confirm both control layers auto-hide during playback, return on a canvas tap, and remain visible while paused.
8. Confirm dual-lock still disables video-surface interaction while the app unlock control remains usable.

CI compilation and archive checks do not replace real-device interaction verification.
