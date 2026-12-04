# Player canvas-tap fix

## Goal

A single tap on the video canvas should reveal both AVKit's native controls and Beixiaoguo's SwiftUI toolbar. Playback controls must still disappear during normal playback; no persistent buttons are added.

## Implementation

- Keep `AVPlayerViewController` as the sole playback controller.
- Attach the canvas-tap observer to the controller root view rather than relying only on `contentOverlayView` hit-testing, which may not deliver canvas taps consistently in some AVKit/iOS 15 layouts.
- Keep `cancelsTouchesInView = false`, both touch-delay flags disabled, and simultaneous gesture recognition enabled.
- Reject touches that hit `UIControl` or one of its descendants/ancestors so native buttons and sliders retain their own actions.
- Preserve existing SwiftUI toolbar placement and the existing auto-hide behavior. No changes to AVPlayerItem creation, stream loading, Range/CENC, episode switching, danmaku, or playback-rate synchronization.

## Layout

The app toolbar continues to render in a separate top band below AVKit's control row: 82 pt of additional clearance in portrait and 42 pt in landscape, with the existing safe-area insets.

## Verification status

- Source change committed to `main`; GitHub Actions build is running.
- Real-device verification remains required on iOS 15.6 and iOS 16.1: tap the video canvas once and confirm both control layers appear; test native play/pause, timeline drag, AirPlay/PiP, and custom toolbar actions.
- This change does not address the separate playback-speed reset issue.
