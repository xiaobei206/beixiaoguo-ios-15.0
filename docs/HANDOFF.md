## PiP API ownership correction — 2026-12-05

- Run #209 (commit `7e7df9b312ba6f0d32ddc0fdb0455845d92eddba`) passed the iOS 15 static guard and SDK dependency validation, then failed Swift compilation: `invalidatePlaybackState()` is an `AVPictureInPictureController` method, not a `ContentSource` method. `SampleBufferPiPSession` now calls `controller.invalidatePlaybackState()`, and the static guard checks the correct owner.
- The previous Run #209 remains a failed run. New Actions must validate the corrected API.

## Static PiP guard correction — 2026-12-05

- Run #208 on commit `0e6d0936101966f09faacbd164dd3ee2308be6e4` was blocked by a static guard that searched for a synthetic single-line Swift method signature while the valid protocol implementation is formatted over multiple lines. The guard now checks the actual `skipByInterval skipInterval` parameter label. `SampleBufferPiP.swift` also imports AVFoundation explicitly for `AVSampleBufferDisplayLayer`.
- Run #208 is not a successful build/test. The async audio-flush correction is present in the subsequent main commit; the next run must verify both source compilation and PiP method signatures.

## CI compile correction — 2026-12-05

- Run #207 (commit `ee952c58063c627719719437d03edff516e3e2aa`) reached the deterministic Swift test build and failed on one concurrency annotation: `AVSampleBufferAudioRenderer.flush(fromSourceTime:)` is async. `SampleBufferPlaybackClock.flushAudio(from:)` now exposes async and awaits the framework operation. No test/build pass is claimed for Run #207.
## Sample Buffer PiP delegate adapter — 2026-12-05

- Added `SampleBufferPiPSession` / `SampleBufferPiPDelegate` using `AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer:playbackDelegate:)` and all required Sample Buffer delegate callbacks: setPlaying, playable time range, paused state, render-size change and skip-by-interval completion. The session strongly retains its delegate because ContentSource keeps the playback delegate weakly.
- The adapter is not yet connected to PlayerManager/CustomMP4PlaybackEngine. The owner must provide shared-clock time range, pause state, setPlaying and seek callbacks, and invoke `invalidatePlaybackState()` after time/rate/playing updates. It is infrastructure only; actual PiP startup/background playback and device validation remain outstanding.
- Apple API contract: the system supports AVSampleBufferDisplayLayer-backed PiP and calls the delegate for setPlaying/timeRange/isPaused/skip/render-size changes. The skip completion must run only after seeking completes and the timebase reflects the new time/rate. Sources: [ContentSource](https://developer.apple.com/documentation/avkit/avpictureinpicturecontroller/contentsource-swift.class), [Sample Buffer delegate](https://developer.apple.com/documentation/avkit/avpictureinpicturesamplebufferplaybackdelegate), [skip callback requirements](https://developer.apple.com/documentation/avkit/avpictureinpicturesamplebufferplaybackdelegate/pictureinpicturecontroller%28_%3Askipbyinterval%3Acompletion%3A)).
