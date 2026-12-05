## M0 media pipeline foundation — 2026-12-05

- Added `AVAssetReaderMP4Demuxer` prototype for local progressive MP4. It uses `AVAssetReaderTrackOutput(outputSettings: nil)` and preserves per-sample DTS, PTS, duration, sync-sample flag and format description. This proves the local-file compressed-sample route only; it is **not** yet the StreamLoader RAM-only/CENC/HTTP Range path.
- Added `VideoToolboxDecoder` for H.264 / HEVC. It requires hardware decode by default and queries `kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder`; a successful session creation alone is not counted as hardware decode. Compressed samples are submitted unchanged in caller-supplied decode/DTS order. Callback outputs carry PTS and decoder generation.
- Added `SampleBufferPlaybackClock` and `SampleBufferVideoRenderer` using `AVSampleBufferAudioRenderer`, `AVSampleBufferRenderSynchronizer` and `AVSampleBufferDisplayLayer`, with iOS 17+/macOS 14+ renderer and iOS 15/16 display-layer enqueue adapters.
- These are M0 building blocks only. Decoder callback-to-reorder/display scheduling, audio mux/timestamps, Sample Buffer PiP, interruption/background reconstruction and main-app engine activation remain unfinished until subsequent commits and CI validation.
- CI Run #206 for commit `03e4fb5fe2b99bd656b608bca891340e415299f0` failed at the newly added static check because the first attempt to add the persisted `PlaybackLabConfig.enginePolicy` field was omitted from the commit. The guard correctly blocked tests/build. This follow-up adds the missing model field and migration; the previous failed run remains recorded as failed.
- The next CI run must validate Swift/API compilation of these new files. No version bump, IPA, or Release is claimed from this change.

## Playback Core implementation update — 2026-12-05

- Follow-up implementation now persists `PlaybackEnginePolicy` inside `PlaybackLabConfig` (legacy settings migrate to `automatic`) and surfaces `自动（MP4 优先自研核）` / `仅使用 AVPlayer` in Playback Lab.
- The More menu now copies a full playback diagnostic report. The live overlay/report exposes the actual route decision and fallback reason; codec, VT hardware, custom decode FPS, true displayed FPS and A/V sync are explicitly UNKNOWN until a real custom engine is active. Do not substitute zero or AVPlayer access-log values for self-engine metrics.
- Safety rule: `PlaybackEngineRouter` defaults `customEngineEligible=false`; PlayerManager currently passes false, so automatic MP4 remains on AVPlayer until CustomMP4Engine is implemented and activated. HLS/AirPlay/unsupported media retain AVPlayer paths.
- Core package links the standalone Playback Core product; Codable round-trip and legacy migration are covered by Core tests. Static CI now guards the target, persistent setting, diagnostic copy, and safe fallback.
- Initial foundation commit `6f8d9546b6126d63978733dec50e9d4ef8659e71` Actions Run #205: iOS 15 static check, SDK resolution/checksum, deterministic Core tests (including new Playback Core tests) and live anonymous SDK smoke test passed; simulator Release build was still running at the time of this update. Archive/IPA/package/Release are not yet claimed complete.
- No new app version or Release was created in this follow-up because the self-owned decode/audio/render/PiP engine is not complete.

## Product authorization override — 2026-12-05

- The product manager explicitly authorized continuous M0–M7 implementation on `main`, waiving the prior human stop gates A/B/C and all between-stage manual confirmation pauses. This is the controlling execution instruction and supersedes earlier procedural blockers below.
- The authorization permits implementation and a test-candidate Release before physical-device acceptance; it does **not** turn missing evidence into a pass. Do not claim Gate A field diagnostics, VideoToolbox hardware decode, 3×–5× A/V sync, Sample Buffer PiP, thermal/memory behavior, or iOS 15.6 / 16.1 device acceptance until measured on the actual devices.
- Latest baseline before this implementation: main `0e7696276083ddca445cf2bac6e8a3f7ec8681fd`; formal latest Release `v1.0.41` / Build 41, with unsigned IPA published. The Release workflow is triggered only by a `main` push commit message containing `publish-release`.
- Current app still plays through AVPlayer. Existing HLS, AirPlay, Range/CENC, RAM cache, PiP, progress, danmaku, episode paging and business paths must be preserved.
- M0 foundation now adds a separate SwiftPM product/target `BeixiaoguoPlaybackCore`: a stable bounded PTS reorder buffer (overflow back-pressures rather than drops), a 60 Hz display-opportunity selector that discards only already-decoded frames before enqueue, and deterministic engine-routing rules. This is scheduling/routing infrastructure, **not yet a working custom playback engine**.
- CI result for the implementation commit is pending until its exact GitHub Actions run completes. Only actual job conclusions may be reported.

## Architecture frozen — Beixiaoguo Playback Core (2026-12-06)

- User approved and froze `docs/PLAYBACK-CORE-ARCHITECTURE.md`; the three implementation patches below are part of the frozen constraints. This freezes design only, not permission to start M0 source implementation.
- B-frame ordering: AVAssetReaderTrackOutput with nil outputSettings returns compressed samples in decode order. VideoToolbox callbacks are not guaranteed to arrive in display order. Require a PTS reorder queue between VT output and display scheduling. Start with a 4–8 frame capacity budget, then size/advance its safe watermark from actual codec reorder depth / GOP / VT in-flight PTS; 4–8 is not a universal fixed maximum.
- Display memory: after full dependency-preserving decode and PTS reorder, drop frames that miss the display deadline before enqueueing to AVSampleBufferDisplayLayer. Never enqueue every decoded IOSurface and rely on the Layer to catch up; bound VT in-flight, reorder and Layer queues.
- M3 RAM-only source: M0 uses local decrypted MP4 with AVAssetReader. M3 retains 0 media-body disk writes and current StreamLoader Range/CENC source. Test AVAssetReader over the custom AVURLAsset resource loader rather than asserting unsupported status without evidence. The default M3 plan reserves a lightweight in-memory ISO-BMFF demuxer if Reader cannot meet RAM-only/seek/range requirements. Existing CENC.swift has partial moov/track/sample-layout/protection box parsing, not a general demuxer.
- M0 hard gates on iOS 15.6: confirm VT hardware decode property true; measure synchronizer 3×/4×/5×; compare timeDomain and spectral for continuous sound, no audible artifacts or A/V drift; test native Sample Buffer PiP and system command callbacks at 3×/4×/5×; perform post-decode display selection before Layer enqueue and prove bounded IOSurface / queues.
- Gate A: Build 1.0.41 / 41 has passed GitHub Actions Run #201 and was formally published. The remaining prerequisite is physical iOS 15.6 diagnostic evidence from the user's phone. M0 implementation remains blocked until this diagnostic is closed.
- Keep main App playback code untouched. No `libmpv`. HLS / AirPlay remain on AVPlayer. This was a documentation-only amendment.

## Beixiaoguo Playback Core — design proposal (pending user approval)

- Architecture proposal: independent Swift package + independent M0 demo app; no libmpv; MP4 custom engine only; HLS / AirPlay remain on AVPlayer.
- Rendering / PiP: AVSampleBufferDisplayLayer + AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer:playbackDelegate:), minimum iOS 15.0. Implement all Sample Buffer PiP delegate behavior. Keep an OS-specific renderer adapter because legacy display-layer enqueue methods are deprecated from iOS 17 onward.
- Video: VideoToolbox hardware decode; submit compressed access units in decode/DTS order with all reference dependencies intact; collect output callbacks by PTS and reorder before display. Only drop stale decoded frames at the post-decode display scheduler. Seek from the preceding legal sync / recovery point, decode forward, and suppress pre-target output.
- Demux: M0 first uses AVAssetReaderTrackOutput(outputSettings: nil), which returns stored-format samples in decode order without decoding. Define a demuxer interface; only implement an ISO-BMFF parser if M0 proves AVAssetReader cannot meet required seek / CENC / Range needs.
- Audio: AVSampleBufferAudioRenderer + AVSampleBufferRenderSynchronizer, explicit timeDomain default and spectral A/B; AVAudioEngine + AVAudioUnitTimePitch remains a fallback review, not the primary design.
- Main App future: PlaybackEngine abstraction with AVPlayerEngine and CustomMP4Engine; decouple DanmakuDrawingView from its current AVSynchronizedLayer(playerItem:) to MediaClock before custom engine integration.
- M0 directory, DTS/PTS, B-frame reorder, keyframe seek, PiP, audio synchronization and device acceptance are specified in docs/PLAYBACK-CORE-ARCHITECTURE.md.
- Gate A first: finish formal Build 41 publication and collect the missing actual rate / media-time / buffering samples on iOS 15.6. Gate B: do not write M0 or main App code until the user confirms this proposal. Gate C: no main App integration until M0 passes real-device 1×–5× / PiP / A/V sync / thermal acceptance.
- This commit is documentation only; no source code or playback behavior changes.

## Build identity correction — v1.0.40 / Build 40

- 2026-12-06 review of Actions Run #199: iOS 15 static checks, Core tests, anonymous SDK smoke test, simulator Release build and device Archive all passed. IPA packaging failed because `.release-version` was `1.0.40` while `project.yml` still embedded marketing/build versions `1.0.39` / `39`; the packaging step therefore produced a v1.0.39 IPA and could not find the expected v1.0.40 asset.
- `project.yml` is now aligned to `1.0.40` / `40`. The iOS 15 static gate also checks release/marketing/build identity before the expensive build steps.
- The corrected CI run and formal Release publication remain pending until the new push workflow completes. No physical iOS 15.6 / 16.1 playback acceptance is implied.

## Current release candidate — v1.0.41 / Build 41

- Scope: add passive iOS 15+ high-rate playback telemetry in response to the 2026-12-05 iOS 15.6 / Build 40 field report. Do not change decode, buffering, audio pitch, startup, Range loading, or rendering defaults.
- At selected rates >=2×, a one-second wall-clock DispatchSourceTimer samples the active AVPlayer item independently of periodic media-time callbacks. This intentionally continues while AVPlayer is waiting/buffering.
- Each `PLAYBACK_SAMPLE path=high_rate` records selected target rate, actual AVPlayer.rate, media-time advancement per wall second, timeControlStatus, waiting reason, contiguous buffer-ahead, playback-likely-to-keep-up / empty / full flags, optional accessLog dropped-frame / stall / observed-bitrate values, and audioTimePitchAlgorithm.
- `PLAYBACK_RATE_CHANGE_RESULT` records the actual rate and timeControlStatus immediately after applying a menu rate.
- Field evidence so far: video was HEVC 1080p/30fps, estimated 1.18Mbps; readyToPlay initially reported empty buffer and not-likely-to-keep-up. Rate changes 1→2→3 were logged, but no actual post-change rate or time-progress samples existed. The final copied snapshot had no current item, so actualRate=0 is not a playback-time measurement.
- Range telemetry showed overlapping ~25MB AVFoundation requested ranges. requestedBytes is the sum of requested intervals, not network bytes. StreamLoader currently creates an independent CDN task per outstanding range; overlap is a performance hypothesis, not yet a proven cause.
- Do not add an AVPlayerItemVideoOutput for diagnostics. Keep iOS 15 temporary NV12 and iOS 16+ BGRA behavior unchanged.
- Run #200 validated the v1.0.40 bundle-version correction and formal Release publication. CI for v1.0.41 must pass static guards, Core tests, SDK smoke test, simulator Release build, device Archive, IPA packaging, and artifact upload. Physical-device playback acceptance remains distinct from CI.

## Current release candidate — v1.0.40 / Build 40

- Purpose: gather 3× playback-stutter evidence on iOS 15.6 without changing default playback behavior.
- Defaults remain unchanged: iOS 15 keeps the v1.0.39 playImmediately startup path, temporary NV12 swipe-capture output, and high-rate neighbor-preview deferral. iOS 16+ keeps the v1.0.37 permanent BGRA output and existing preview behavior.
- Active MP4 StreamLoader emits one-second Range windows with request count/bytes, requestedOffset continuity/gap/backtrack counts, up to six sample ranges per second, actual in-memory prefix/CDN delivery bytes, and prefix hit ratio. HLS has no StreamLoader Range body telemetry.
- At readyToPlay, one-time metadata records the codec FourCC where available, nominal frame rate, estimated data rate, resolution, audioTimePitchAlgorithm, canPlayFastForward, automaticallyWaitsToMinimizeStalling, and buffer prediction flags.
- Copied diagnostics add the live AVPlayer snapshot, target/actual rates, timeControlStatus, waiting reason, buffer flags, continuous buffer-ahead estimate, active episode RAM cache completeness (nil means UNKNOWN, not zero), optional accessLog fields, and the latest 180 in-memory playback telemetry events.
- Never add an AVPlayerItemVideoOutput for diagnosis. Existing output creation sites remain exactly two: the iOS 15 gesture-only output and the iOS 16+ permanent BGRA path.
- Two Playback Lab experiments are opt-in, non-persistent, and reset when the app restarts: iOS 15 new-item startup (playImmediately default vs direct rate setting) and audio pitch (item default / spectral / varispeed). iOS 16+ does not apply the experiments. Startup experiment affects new-item startup only; audio pitch changes the current iOS 15 item immediately.
- Range access patterns are heuristic evidence only. Discontinuous requests do not prove I-frame-only decode, and continuous requests do not alone prove a decoder/render root cause.
- Required automation: ./scripts/check-ios15.sh, deterministic swift test --package-path BeixiaoguoCore, SDK smoke test, simulator Release build, device Archive, SideStore IPA packaging and artifact upload. Physical iPhone 13 Pro Max iOS 15.6 / 16.1 tests remain required; CI is not device acceptance.

## Historical release — v1.0.39 / Build 39 (baseline)

- Focus: correct the cross-version scope of v1.0.38 while retaining its iOS 15 high-rate mitigation.
- iOS 15.x: attach the bi-planar NV12 AVPlayerItemVideoOutput only after vertical gesture intent; remove it after capture/cancellation/item replacement/dismissal. Defer speculative AVAssetImageGenerator neighbor-frame decoding while selected speed is above 2×.
- iOS 16.0+: restore the v1.0.37 permanent BGRA output on each live AVPlayerItem and continue neighbor-frame extraction at all selected speeds. Do not run the temporary-output lifecycle or >2× preview-defer policy on iOS 16+.
- The iOS 15 playImmediately(atRate:) path, iOS 16+ AVPlayer.defaultRate path, rate choices, one AVPlayer, transition timing, PiP, AirPlay and danmaku remain unchanged.
- The iOS 16+ permanent output is released when its AVPlayerItem is detached; iOS 15 temporary output is detached on every exit path.
- Static CI explicitly asserts both availability branches. CI must pass Core tests, iOS 15 static checks, simulator Release build, device Archive, SideStore IPA packaging and artifact upload.
- Physical acceptance is still required on the same iPhone 13 Pro Max hardware: iOS 15.6 and iOS 16.1 at 3×/4×/5×, repeated vertical swipes, first-frame cover, PiP and AirPlay. Do not describe CI as physical-device validation.

## Historical release — v1.0.38 / Build 38 (superseded by v1.0.39)

- v1.0.38 passed GitHub Actions Run #193 and was formally published.
- Its NV12 temporary-output and >2× preview-defer changes were not availability-gated and therefore also changed iOS 16+ behavior. Keep it as a historical release; use the v1.0.39 build for the corrected per-OS behavior.
- No physical iOS 15.6 / 16.1 acceptance result was established by Run #193.

## Historical release — v1.0.37 / Build 37

- Current release/build identity: v1.0.37 / Build 37; minimum iOS 15.0.
- GitHub Actions Run #190 on commit 0f58102 passed the iOS 15 static gate, SDK checksum resolution, deterministic Core tests, real anonymous SDK smoke test, simulator Release build, device Archive, SideStore IPA packaging and artifact upload.
- CI validation does not replace physical iOS 15.6 / 16.1 verification of rapid repeated next/previous swipes, low-memory behavior, first-frame cover timing, PiP and AirPlay.

## Playback cache architecture — v1.0.37

- PlaybackLabView observes PlayerManager and PlaybackLabStore directly; do not rely on nested PlayerManager @Published state being forwarded through AppModel.
- Balanced playback target: retain up to 2 previous episodes, the active episode, and prepare up to 5 upcoming episodes. Actual media-body bytes stay under a bounded app-owned RAM budget.
- StreamLoader speculative Range reads use a shared ephemeral URLSession pool, strict Content-Range validation, soft metadata probing, and no URLCache disk writes for media-body prefetch.
- HLS still receives resource preparation only; HLS segment-body prefetch is not implemented and must not be reported as RAM body cache.
- Playback diagnostics expose actual retained bytes and episode-window state. Validate Core tests, iOS 15 static checks, simulator build, device Archive, and physical iOS 15.6 / 16.1 playback before publishing a formal release.

## v1.0.37 — coupled vertical episode paging

- Vertical paging is gesture-coupled: the current live AVPlayerLayer follows the finger while the immediately previous/next full-screen slot moves in lockstep. An uncommitted drag springs back without changing the AVPlayer item or pausing playback.
- A committed swipe snapshots the outgoing frame, stages the same single PlayerLayerSurface in the incoming slot, and calls playEpisode immediately in parallel with the remaining slide. The old 110 ms pre-transition sleep is removed. Quick flicks use 100–140 ms projected-momentum timing; slower drags use 160–220 ms.
- First-frame previews are decoded only after the corresponding MP4 byte/resource prefetch finishes; at most currentIndex - 1, currentIndex and currentIndex + 1 are retained at 540 × 960 maximum. HLS or unavailable previews use a darkened series-cover / episode-number fallback.
- AVPlayerItemVideoOutput snapshots are reduced before CGImage creation and fall back to the cached preview. PiP, AirPlay and danmaku retain the existing single AVPlayer; danmaku is hidden during the committed transition.
- Incoming-cover release is gated by exact target episode ID and isLoading=false. Because AVPlayerLayer.isReadyForDisplay may not produce a fresh KVO edge after same-layer item replacement on iOS 15/16, playing state plus a 600 ms ready-item fallback prevents a permanently stuck cover.
- Static guards and Core tests cover the three-episode preview window, gesture-coupled transition, boundary resistance and incoming-cover lifecycle. Physical iOS 15.6 / 16.1 verification remains required before a formal release.

## Historical baseline — v1.0.36 / Build 36

- Current release/build identity: v1.0.36 / Build 36; minimum iOS 15.0.
- Discover, Ranking and New Releases use a regular outer VStack with a LazyVGrid for posters; do not reintroduce an outer LazyVStack around those grids.
- Each feed uses one prefetch threshold at index total - 4. Do not attach pagination Tasks to multiple near-bottom cards.
- All three feeds use the shared PaginationFooter with a fixed 56 pt height for loading, retry, idle and end states.
- SeriesCard poster geometry is established by a 0.72 aspect-ratio Color.clear base; CoverImage belongs in the overlay and must not determine the cell's size.
- Pull-to-refresh keeps the existing list visible while fetching; reset responses replace the list only after success. Failed refreshes retain old items and expose a refresh retry; failed next-page requests retain items and retry the same cursor.
- Ranking and New Releases use page-level de-duplication and append(contentsOf:); New Releases reuses static DateFormatter instances.
- Preserve v1.0.35 AppModel-owned unstructured feed tasks, UUID-owned cleanup, independent per-tab errors, and CancellationError / NSURLErrorCancelled filtering.
- GitHub Actions must pass Core tests, iOS 15 static regression checks, simulator build, device Archive and IPA packaging. iOS 15.6 / 16.1 real-device cold start, refresh and repeated-pagination tests remain required.

## v1.0.35 historical baseline

- AppModel owns Home, Ranking, New Releases and Hot Search tasks independently of SwiftUI view lifetime.
- Cancellation errors are treated as cancellations rather than feed failures; each feed has its own error property and request handles are cleared only by their owning UUID.
- Initial feed loading starts from onAppear-created Tasks; keep refreshable attached to the persistent ScrollView.

# iOS 15 player development handoff

## Current release correction — v1.0.32

- Release/build target: 1.0.32 / Build 32; minimum iOS 15.0.
- Narrow the More panel to a maximum width of 248 pt (from 296 pt) while preserving existing row heights, text sizes, panel alignment, content-height calculation and feature behavior.
- Enable the native ScrollView indicator only when the active page's calculated content height exceeds the available viewport height; pages that fit remain visually clean.
- Static CI guards cover the 248 pt width and overflow-only indicator condition. Real iOS 15.6 / 16.1 physical-device verification of narrow text rows and landscape overflow remains required.

## v1.0.31 historical release notes

- Release/build target: 1.0.31 / Build 31; minimum iOS 15.0.
- The player More panel was sized from the current page's real row count, with a firm maximum based on remaining screen space, removing the empty lower area on short portrait pages.
- Menu width and row metrics were compacted; the action was renamed “检测更新” without changing the GitHub release lookup.
- Static CI guards enforce content-height calculation, capped overflow scrolling, compact row metrics and the update label. Real iOS 15.6 / 16.1 device verification remains required.

## v1.0.30 historical release notes

- Release/build target: 1.0.30 / Build 30; minimum iOS 15.0.
- Fix the prewarm task lifecycle: it waits for actual playback instead of exiting when AVPlayer.rate is temporarily zero. Every exit path clears only its own task ID so a stale completed task cannot block retries.
- Buffering/pause cancels speculative work while retaining already downloaded RAM bytes; playback recovery schedules a fresh run.
- Playback Lab runtime status displays the actually applied configuration and explicitly identifies pending edits. Delay 20 seconds means a longer wait, not more performance.
- Current HLS streams are reported as HLS body-prefetch unsupported (resource resolution only); this distinguishes expected zero-body-cache from MP4 cache startup failure.
- CI adds static regression checks for task identity cleanup, actual playing-state gating, applied configuration display, delay semantics and HLS cache messaging.
- Real iOS 15.6 / 16.1 device verification remains required.

## v1.0.29 historical release notes

- Release/build target: 1.0.29 / Build 29; minimum iOS 15.0.
- Vertical swipe transition is a push: the outgoing episode exits in the swipe direction; after the new episode identity arrives, the incoming video is staged without animation at the opposite edge under the first-frame cover, then enters only after its first frame is ready. Up -> next enters from the bottom; down -> previous enters from the top.
- Playback caching is unchanged: the default balanced profile waits for 3 seconds of stable playback, prepares two upcoming episodes and prefetches MP4 body bytes into bounded RAM (default budget up to 128 MiB; per-upcoming-episode target up to 32 MiB). HLS currently prepares playback resources only; segment-body prefetch remains separate. No media body is intentionally written to flash.
- CI static regression gate now checks that the incoming edge is opposite the swipe and is staged without animation before the first-frame entrance.
- Real iOS 15.6 / 16.1 physical-device verification of the corrected transition remains required.

## v1.0.28 historical release notes

- Release/build target: 1.0.28 / Build 28; minimum iOS 15.0.
- One DragGesture replaces competing drag and simultaneous long-press recognizers. A 450 ms Task starts temporary 2x only if movement stays within 12 pt; movement past 12 pt cancels the pending hold and remains an episode/brightness/seek gesture.
- @GestureState cleans interrupted gestures. PlayerManager separates baseSpeed from effective speed and models off/held/locked. Normal release restores baseSpeed; down locks 2x without changing baseSpeed; while locked, no-swipe release retains lock, up unlocks and restores baseSpeed. Menu selection clears lock; dismissal restores baseSpeed.
- iOS 16+ defaultRate KVO ignores stale self-generated rate events during holds/locks.
- Local TV handoff matches PiP's 44×44 pt dark circle and fine white outline, with a 22×22 pt glyph and no fixed inner outer frame.
- Manual swipe, autoplay, drawer selection and season selection use the shared 0.5-second post-start auto-hide path. Locked 2x only leaves a small status label.
- Added PlayerManager tests for 5x restoration, lock/unlock, no-swipe repeat hold, menu speed selection and dismissal. Real iOS 15.6 / 16.1 touch and icon verification remains required.


## Current target

Repository: `xiaobei206/beixiaoguo-ios-15.0`  
Branch: `main`  
Custom-player implementation baseline: `8a6ce7afd3c9c762399730ba4bad8ea347f5ee75`  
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
- Use a unique release/build version for every installable test package. The previous v1.0.20 tag points to the pre-custom-player commit `d9256cc`; the current player work is version v1.0.23 / Build 23.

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

## Release identity correction

- Formal Release v1.0.20 is tagged to commit `d9256cc167de7292c005c8f6d35fc0a9d8c369a6`, which predates the custom SwiftUI player.
- The custom-player commit is `8a6ce7afd3c9c762399730ba4bad8ea347f5ee75`; its Actions artifact built successfully but shared the old 1.0.20 marketing/build version.
- This follow-up bumps marketing version and build to 1.0.21 / 21 and lets the workflow publish v1.0.21 only after its full test/build job succeeds.
- CI for the custom player at commit 8a6ce7 passed iOS 15 compatibility checks, Core tests, real SDK smoke test, simulator build, device archive and SideStore IPA packaging.
- Physical-device acceptance remains required for PiP start/stop, AirPlay routing, local TV handoff, touch gestures and portrait/landscape placement.


## v1.0.22 playback cache foundation (in progress)

- Separate truthful RAM media-byte progress from resource preparation; a resolved playback URL is not reported as a fully cached episode.
- StreamLoader preloads in 1 MiB HTTP Range chunks, validates every response length, decrypts at the original CENC byte offset and only reports bytes actually retained.
- Small MP4 episodes are cached in full whenever they fit the bounded per-episode RAM allocation; larger files stay within the configured RAM budget. Media bodies are never written to flash.
- Balanced profile begins preparation after 3 seconds and targets the next two episodes; active playback receives a later RAM fill pass after upcoming first-play data is prepared.
- Transient pause/buffering cancels speculative tasks but preserves bytes already downloaded in RAM; preparation restarts when stable playback resumes.
- Playback Lab reports active and upcoming episode cache progress separately.


## v1.0.22 · playback cache baseline

- Release/build identity: 1.0.22 / Build 22; minimum deployment target remains iOS 15.0.
- SDK: Openhongguo exact 1.0.7; official XCFramework checksum is pinned and guarded by scripts/check-ios15.sh.
- Media prefetch: bounded 1 MiB Range chunks, per-response length validation, truthful cached/total byte reporting, CENC decryption at original file offsets, and no media-body flash writes.
- Preparation/resolution is distinct from the media RAM cache. Upcoming MP4 episodes use the configured bounded cache; small short dramas can be fully cached when they fit. HLS currently receives resource preparation only; its segment-body prefetch remains a separate follow-up and must not be reported as cached.
- During current playback, remaining RAM budget is used to extend the active MP4 prefix after upcoming episode first-play data has been prioritized. Buffering pauses speculative downloads while retaining already downloaded bytes.
- Playback Lab exposes independent resource-prewarm and media-body-to-RAM switches. With body prefetch disabled, MP4/CENC file metadata is still prepared but media-body bytes are not downloaded speculatively. Existing v1 settings decode with body prefetch defaulting to enabled.
- The player waits for AVPlayerItem readyToPlay before resuming a new episode and observes AVPlayerLayer.isReadyForDisplay; the transition pauses and covers the old item until the new frame is available.
- Seek preview: horizontal lower-half scrub and timeline drag share AVAssetImageGenerator thumbnails, target time, total duration and progress; center play/pause button is hidden while either scrub interaction is active.
- Touch behavior: long press temporarily selects 2x; swipe down locks; next hold swipe up restores the previous speed.
- Header arrangement: speed / AirPlay / More first row; rotate at the far right of second row; PiP and local TV handoff remain separate below episode metadata.
- Android timing: control bar 3 seconds idle; transient messages 2 seconds; after switching previous/next episode, controls hide after 0.5 seconds. Menu sheets/panels remain explicitly user-dismissed.
- CI is required for each commit. Physical iOS 15.6 / 16.1 verification remains outstanding for thumbnails, hold gesture, CENC, first-frame transition, AirPlay, local-TV handoff and PiP.


- Danmaku overlay now follows AVPlayerLayer.videoRect instead of covering the entire screen: it is sized and positioned to the actual aspect-fit video image, with its four-lane block beginning around 36% of that image height so portrait comments stay clear of the notch and header buttons.


## v1.0.23 · portrait danmaku positioning correction
- Release/build identity: 1.0.23 / Build 23; Openhongguo SDK remains pinned to exact 1.0.7.
- For portrait-shaped visible video rectangles, the four danmaku lanes start at approximately 68% of the actual video image height; landscape-shaped video remains at 36%. The lane block is clamped above the image bottom to preserve room for transport controls.
- The earlier 36% baseline was too close to the middle of the image and did not satisfy the requested lower placement. Real-device visual verification on iOS 15.6 / 16.1 is still pending.


## v1.0.24 · Android gesture arbitration and orientation layout

- Fix ordinary vertical swipes being swallowed by the simultaneous long-press recognizer: long press now requires 2.0 seconds and allows at most 10 pt movement; vertical movement beyond 12 pt promotes a hidden-controls gesture from reveal-only to normal gesture handling.
- Gesture contract: up/down swipes only change episodes. A stationary 2.0-second hold temporarily selects 2x; releasing restores the previously selected playback rate. There is no swipe-to-lock/unlock speed mode.
- Use the explicit `doubleSpeedState` when deciding whether a hold starts from a locked state; do not infer the lock solely from `speed == 2.0`.
- Landscape actions stay in the order lock, rotate, speed, AirPlay, More in one right-aligned row. Portrait places rotate in the old speed slot and speed below AirPlay.
- Local TV glyph is 24 × 28 pt inside the existing 44 pt target. PiP remains 44 pt.
- Auto-hide invariant: because touch-down cancels the pending timer to keep controls alive during a gesture, every completed tap and temporary-2x release must restart the three-second idle timer. Horizontal seek restarts the timer after playback state settles; brightness status text must clear after two seconds so it cannot keep chrome visible indefinitely.
- Portrait video layer is full-size and centered again; it is not shifted down to make room for comments. Portrait danmaku appears in a clipped 96 pt band immediately above the actual video image only when that full band exists; if portrait footage fills the screen height, danmaku is hidden rather than painted over the video. Landscape danmaku remains inside the video's upper 12%.
- Double-speed hold direction is sampled after PlayerManager.beginHold(), matching Android when the selected menu speed is already 2x.
- CI static checks now assert these interaction and layout contracts. Physical iOS 15.6 / 16.1 verification is still required; simulator/CI cannot validate the actual touch feel or Dynamic Island spacing.
