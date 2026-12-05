# Android-style custom player interaction

Release target: v1.0.28 / Build 28. Openhongguo SDK is pinned to exact 1.0.7. The previous v1.0.20 formal tag predates this custom-player implementation; do not install it to evaluate this interaction.

## Goal

Use the current player interaction in `xiaobei206/kaixinguo-android` as the behavioral reference while retaining the iOS 15 app's existing AVPlayer / media-loading pipeline. This replaces the previous dual-control-layer arrangement.

## Layout

- **Portrait header:** back and episode metadata on the left; rotate takes the former speed-button position in the first row, followed by system AirPlay and More. The speed capsule sits directly below AirPlay on the second row, clear of the Dynamic Island/notch. PiP and local TV handoff are separate buttons below the episode metadata.
- **Picture in Picture:** independent 44 pt floating button below the episode metadata, aligned with the title start at the upper-left. It is not placed at the lower-right and is not hidden in More.
- **Local TV handoff:** the glyph is drawn in a roughly 22 × 22 pt area inside a 44 × 44 pt target. The target matches PiP's dark circle and fine white outline; the glyph has no fixed outer frame.
- **Portrait bottom:** 10-second rewind/forward, current/total time and draggable timeline above a dedicated episode-sheet entry.
- **Landscape:** touch/orientation lock, rotate, speed, AirPlay and More are kept in this exact order in one continuous row at the upper-right; no second toolbar row. There is no episode-sheet entry. The time/battery capsule stays centered at the top while player controls are visible.
- **Battery icon:** white at 50% and above; yellow from 21% through 49%; red at 20% and below. Time and percentage text remain white.
- **More panel:** speed, quality, sleep timer, YouTube-style sliding switch for playback diagnostics, danmaku switch, favorite, series details, and GitHub latest-release checking.

## Touch behavior

- Preserve the two-tap flow after chrome auto-hides: the first short canvas tap reveals controls without pausing; a second tap with controls visible toggles playback. Movement beyond touch slop remains a gesture; hidden controls must not swallow vertical episode changes or horizontal brightness/seek gestures.
- While playback is running, there is no central pause button; a video-canvas tap pauses. While paused and after the first video frame is ready, show only a rounded vector play triangle (54 pt glyph, 88 pt hit target). Tapping the triangle resumes playback and immediately hides the chrome. Hide the play affordance while scrubbing, seeking, holding or loading.
- The timeline is draggable and the left/right skip buttons seek by 10 seconds. Timeline dragging and horizontal seek share the same thumbnail/time preview.
- Vertical swipe up goes to the next episode; swipe down goes to the previous episode. Invalid boundary swipes show a short message instead of switching.
- Ordinary vertical swipes switch episodes: up goes to the next episode and down to the previous episode. A single DragGesture starts a 450 ms hold timer; movement beyond 12 pt cancels the timer.
- After a stationary 450 ms hold wins, 2x stays active until release. When unlocked, up by 40 pt enters “松手锁定倍速”; it remains confirmed until returning inside 28 pt. Releasing in that state locks 2x and preserves baseSpeed; releasing without confirmation restores the selected base rate.
- During a locked repeat hold, down by 40 pt enters “松手退出倍速”; it remains confirmed until returning inside 28 pt. Releasing in that state unlocks and restores baseSpeed; no swipe or an up swipe retains the lock. Light haptics fire only on entering a confirmation state.
- While holding, hide the normal toolbar, bottom transport controls, PiP/cast affordances and diagnostics. Show one of four prompts (“上滑锁定倍速” / “松手锁定倍速” / “下滑退出倍速” / “松手退出倍速”), a fine white progress line and animated 2.0× status. In portrait the status replaces the episode-sheet entry without changing its reserved height; landscape places the status below the progress line.
- The lock state is explicit (off / held / locked) and separate from selected base speed. Menu speed selection clears a lock and updates baseSpeed; dismissal restores it; locked 2x survives episode transitions.
- @GestureState tracks the drag lifetime and cleans up speed, seeking, and interrupted swipe state when SwiftUI cancels the gesture.
- Horizontal swipe in the upper half adjusts screen brightness; horizontal swipe in the lower half previews a real video-frame thumbnail, target time and total duration, then seeks on release. A valid long-press temporarily enables 2x; swipe up while held locks it, and a later hold with swipe down restores the previous speed. Directional locking is evaluated only after the long-press has actually won.
- Controls auto-hide after three seconds of playback idle; after every real episode identity change (manual swipe, autoplay, drawer selection or season selection), controls auto-hide 0.5 seconds after playback starts. The shared observer preserves the last non-nil episode ID across loading. Locked 2x only displays a small non-interactive status label; it does not pin the whole toolbar. Menus and paused/loading/scrubbing states keep their relevant controls visible.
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

- In **portrait device orientation**, the video surface stays full-size and centered. Danmaku uses a clipped 96 pt band immediately above the actual aspect-fit video image only when that entire band fits below the top controls and above the image; if portrait footage fills the available height, danmaku is hidden rather than covering the video. This avoids shifting the video layer down just to create a comments area.
- In **landscape device orientation**, danmaku is constrained to the actual AVPlayerLayer.videoRect and starts at approximately 12% of that image height, keeping all lanes in the upper part of the video.
- videoRect is refreshed after AVPlayerLayer layout and first-frame readiness; the portrait reserved band is recalculated from the video-frame top whenever the device or source aspect ratio changes.
