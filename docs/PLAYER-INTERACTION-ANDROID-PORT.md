# Android-style custom player interaction

Release target: v1.0.23 / Build 23. Openhongguo SDK is pinned to exact 1.0.7. The previous v1.0.20 formal tag predates this custom-player implementation; do not install it to evaluate this interaction.

## Goal

Use the current player interaction in `xiaobei206/kaixinguo-android` as the behavioral reference while retaining the iOS 15 app's existing AVPlayer / media-loading pipeline. This replaces the previous dual-control-layer arrangement.

## Layout

- **Portrait header:** back and episode metadata on the left; speed, system AirPlay and More on the first row; rotate at the far right of the second row. PiP and local TV handoff are separate buttons below the episode metadata.
- **Picture in Picture:** independent 44 pt floating button below the episode metadata, aligned with the title start at the upper-left. It is not placed at the lower-right and is not hidden in More.
- **Portrait bottom:** 10-second rewind/forward, current/total time and draggable timeline above a dedicated episode-sheet entry.
- **Landscape:** no episode-sheet entry. Put the lock control in the top action row, and center the time/battery capsule at the top while player controls are visible. The capsule is not a permanent reveal affordance.
- **Battery icon:** white at 50% and above; yellow from 21% through 49%; red at 20% and below. Time and percentage text remain white.
- **More panel:** speed, quality, sleep timer, YouTube-style sliding switch for playback diagnostics, danmaku switch, favorite, series details, and GitHub latest-release checking.

## Touch behavior

- When controls are hidden, the first tap reveals them; it does not also pause the video.
- When controls are visible, a video-canvas tap toggles play/pause.
- The center play/pause button remains separate from the timeline.
- The timeline is draggable and the left/right skip buttons seek by 10 seconds. Timeline dragging and horizontal seek share the same thumbnail/time preview. The center play/pause button is hidden while either scrubbing interaction is active.
- Vertical swipe up goes to the next episode; swipe down goes to the previous episode. Invalid boundary swipes show a short message instead of switching.
- Horizontal swipe in the upper half adjusts screen brightness; horizontal swipe in the lower half previews a real video-frame thumbnail, target time and total duration, then seeks on release. Long-press temporarily enables 2x; swipe down while held locks it, and a later hold with swipe up restores the previous speed.
- Controls auto-hide after three seconds of playback idle; transient messages disappear after two seconds; after switching previous/next episode, controls auto-hide after 0.5 seconds. Paused, loading, locked, scrubbing, open-menu and open-sheet states keep relevant controls visible. Menu panels themselves are dismissed by selection or an explicit close/outside action, not by a short timer.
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


## Danmaku placement

- The overlay is constrained to the current AVPlayerLayer.videoRect (the actual aspect-fit image area), not the full device screen or the safe-area-excluded player canvas.
- The four lanes begin at approximately 68% of the visible video image height for portrait-shaped video, close to the lower playback area; landscape-shaped video retains a 36% start. Both are clamped to fit above the video image bottom and leave room for the transport controls.
- videoRect is refreshed after AVPlayerLayer layout and first-frame readiness; aspect-ratio changes resize and reposition the overlay with the video.
