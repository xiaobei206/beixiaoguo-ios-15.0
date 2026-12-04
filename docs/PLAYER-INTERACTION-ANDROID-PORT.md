# Android-style custom player interaction

Release target: v1.0.21 / Build 21. The previous v1.0.20 formal tag predates this custom-player implementation; do not install it to evaluate this interaction.

## Goal

Use the current player interaction in `xiaobei206/kaixinguo-android` as the behavioral reference while retaining the iOS 15 app's existing AVPlayer / media-loading pipeline. This replaces the previous dual-control-layer arrangement.

## Layout

- **Portrait top row:** back to the caller, episode number above the series title, speed, rotate, system AirPlay, local TV handoff, More.
- **Picture in Picture:** independent 44 pt floating button below the episode metadata, aligned with the title start at the upper-left. It is not placed at the lower-right and is not hidden in More.
- **Portrait bottom:** 10-second rewind/forward, current/total time and draggable timeline above a dedicated episode-sheet entry.
- **Landscape:** no episode-sheet entry. Put the lock control in the top action row, and center the time/battery capsule at the top while player controls are visible. The capsule is not a permanent reveal affordance.
- **Battery icon:** white at 50% and above; yellow from 21% through 49%; red at 20% and below. Time and percentage text remain white.
- **More panel:** speed, quality, sleep timer, YouTube-style sliding switch for playback diagnostics, danmaku switch, favorite, series details, and GitHub latest-release checking.

## Touch behavior

- When controls are hidden, the first tap reveals them; it does not also pause the video.
- When controls are visible, a video-canvas tap toggles play/pause.
- The center play/pause button remains separate from the timeline.
- The timeline is draggable and the left/right skip buttons seek by 10 seconds.
- Vertical swipe up goes to the next episode; swipe down goes to the previous episode. Invalid boundary swipes show a short message instead of switching.
- Horizontal swipe in the upper half adjusts screen brightness; horizontal swipe in the lower half previews a seek target and seeks on release.
- Controls auto-hide after three seconds of playback idle. Paused, loading, locked, scrubbing, open-menu, open-sheet and transient-message states keep the relevant controls visible.
- The season/episode drawer is shown only in portrait. It supports season chips, 50-episode ranges for long series, current-episode highlighting/scroll-to-current, independent scrolling, expansion by dragging the handle, and immediate playback on selection. Grid items use a stable identifiable row model, not tuple key paths.

## Rendering and system integration

- `AVPlayerLayer` displays video; there is no `AVPlayerViewController` with a second native transport layer.
- Custom transport, timeline, status, gestures and overlay controls are implemented in SwiftUI.
- `AVRoutePickerView` provides Apple's real AirPlay route picker.
- The TV glyph remains a separate local-handoff button that opens the app's existing `TVHandoffView`.
- The PiP button attaches an `AVPictureInPictureController` to the actual player layer and starts Apple's system PiP. Unsupported or not-yet-possible states provide feedback.
- PlayerManager continues to own the AVPlayer, playback speed, current episode, quality changes, progress recording, stream loading and CENC/Range/HLS behavior.

## iOS 15 boundary

- Minimum deployment target stays at iOS 15.0.
- No SwiftUI `presentationDetents` or other iOS 16-only sheet API is required.
- Existing audio background mode stays enabled for playback/PiP.

## Automated and manual verification

GitHub Actions must pass Core tests, the iOS 15 simulator build, device archive, and unsigned IPA packaging. That does not prove real-device PiP or touch behavior.

- [ ] iOS 15.6 and iOS 16.1: portrait/landscape safe areas, header fit, floating PiP position and auto-hide.
- [ ] iOS 15.6 and iOS 16.1: PiP starts, returns correctly after closing, and continues playback when appropriate.
- [ ] Test system AirPlay separately from local-TV handoff.
- [ ] Test play/pause, skip ±10 seconds, timeline drag, vertical episode swipes and horizontal brightness/seek gestures.
- [ ] Test each More menu item, including timer expiry, diagnostic overlay, danmaku switch, favorite, details return and update check.
- [ ] Test season switch and episode selection in the portrait drawer; verify it is absent in landscape.
- [ ] Confirm locked state still exposes an obvious unlock control.
