import AVKit
import AVFoundation
import QuartzCore
import UIKit
import SwiftUI
import Combine
import BeixiaoguoCore
import BeixiaoguoPlaybackCore

private enum PlayerMenuPage: Equatable {
    case main, speed, quality, sleep
}

private enum PlayerSleepChoice: Equatable {
    case off, episodeEnd, minutes(Int)
}

private enum PlayerGestureMode: Equatable {
    case idle, undecided, revealOnly, vertical, brightness, seeking, holding
}

private struct PlayerEpisodeRow: Identifiable {
    let index: Int
    let episode: Episode
    var id: String { episode.id }
}

struct PlayerScreen: View {
    @EnvironmentObject private var player: PlayerManager
    @EnvironmentObject private var model: AppModel
    @StateObject private var pictureInPicture = PictureInPictureManager()
    @StateObject private var seekThumbnail = SeekThumbnailProvider()

    @State private var showCast = false
    @State private var showEpisodes = false
    @State private var episodeDrawerExpanded = false
    @State private var controlsVisible = true
    @State private var hideChromeAfterEpisodeChange = false
    @State private var isEpisodeTransitioning = false
    @State private var transitionDirection = 0 // +1 next enters from below; -1 previous enters from above
    @State private var outgoingTransitionFrame: CGImage?
    @State private var incomingTransitionFrame: CGImage?
    @State private var outgoingEpisodeNumber: Int?
    @State private var incomingEpisodeNumber: Int?
    @State private var committedTargetEpisodeID: String?
    @State private var waitingForCommittedFrame = false
    @State private var isVideoFrameReady = false
    @State private var playerVideoRect = CGRect.zero
    @State private var episodeTransitionGeneration = 0
    @State private var lastSeekThumbnailRequest = 0.0
    @State private var dualLocked = false
    @State private var statusMessage: String?
    @State private var statusMessageTask: Task<Void, Never>?
    @State private var seekAutoHideTask: Task<Void, Never>?
    @State private var autoHideTask: Task<Void, Never>?
    @State private var transitionWaitTask: Task<Void, Never>?
    @State private var transitionWaitToken: UInt64 = 0
    @State private var showMoreMenu = false
    @State private var morePage: PlayerMenuPage = .main
    @State private var speedPanelOpenedFromMore = false
    @State private var seekGestureStart: Double = 0
    @State private var seekGestureTarget: Double?
    @State private var seekGestureWasPlaying = false
    @State private var scrubPosition: Double?
    @State private var scrubWasPlaying = false
    @State private var isScrubbing = false
    @State private var gestureStartPoint: CGPoint?
    @State private var gestureMode: PlayerGestureMode = .idle
    @State private var gestureStartBrightness: CGFloat = 0.5
    @State private var gestureWasPlaying = false
    @GestureState private var isVideoTouchActive = false
    @State private var holdSpeedTask: Task<Void, Never>?
    @State private var holdStartedLocked = false
    @State private var holdReferenceY: CGFloat = 0
    @State private var holdSwipeDirection: PlayerDoubleSpeedHoldDirection = .none
    @State private var lastNonNilEpisodeID: String?
    @State private var swipeOffset: CGFloat = 0
    @State private var selectedEpisodeRange = 0
    @State private var sleepChoice: PlayerSleepChoice = .off
    @State private var sleepTimerTask: Task<Void, Never>?
    @State private var isCheckingForUpdates = false
    @State private var updateAlertPresented = false
    @State private var updateAlertTitle = ""
    @State private var updateAlertMessage = ""
    @State private var updateReleaseURL: URL?
    @State private var updateAvailable = false
    @AppStorage("beixiaoguo.player.diagnostics") private var diagnosticsVisible = false

    private let commonPlaybackRates: [Float] = [1.0, 1.25, 1.5, 2.0, 2.5, 3.0]
    private let moreMenuRowHeight: CGFloat = 44
    private let moreMenuChoiceRowHeight: CGFloat = 41
    private let moreMenuHeaderHeight: CGFloat = 48
    private let moreMenuSectionGap: CGFloat = 3
    private let accent = Color(red: 1.0, green: 0.25, blue: 0.25)

    private var shouldSuppressAutoNextChrome: Bool {
        player.lastTransitionWasAuto && model.playbackLab.config.suppressControlsOnAutoNext
    }

    private var shouldShowChrome: Bool {
        guard gestureMode != .holding else { return false }
        if player.isSeamlessStandbyPromoting {
            return controlsVisible || dualLocked ||
                player.errorMessage != nil || player.completionMessage != nil ||
                showCast || showMoreMenu || showEpisodes || statusMessage != nil ||
                updateAlertPresented
        }
        // During an automatic handoff, the ended/AVPlayer-waiting states are transient.
        // PlayerManager clears the marker for real pauses and paused-startup paths.
        let loadingOrPausedBlocksHide = shouldSuppressAutoNextChrome
            ? false
            : (!player.isPlaying || player.isLoading)
        return controlsVisible || loadingOrPausedBlocksHide || dualLocked ||
        player.errorMessage != nil || player.completionMessage != nil ||
        showCast || showMoreMenu || showEpisodes || statusMessage != nil ||
        updateAlertPresented
    }

    private var currentHoldPromptState: DoubleSpeedHoldPromptState {
        if holdStartedLocked {
            return holdSwipeDirection == .down ? .releaseToExit : .swipeDownToExit
        }
        return holdSwipeDirection == .up ? .releaseToLock : .swipeUpToLock
    }

    private var hasStatusMessage: Bool {
        player.isLoading || !(player.errorMessage ?? "").isEmpty ||
        player.completionMessage != nil || statusMessage != nil
    }

    private var currentEpisodeRangeCount: Int {
        max(1, (player.currentEpisodes.count + 49) / 50)
    }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let isLandscape = size.width > size.height
            let topInset = max(geometry.safeAreaInsets.top, CGFloat(8))
            let horizontalInset = max(
                max(geometry.safeAreaInsets.leading, geometry.safeAreaInsets.trailing),
                isLandscape ? CGFloat(48) : CGFloat(12)
            )
            let bottomInset = max(geometry.safeAreaInsets.bottom, CGFloat(0))
            let episodeBarHeight = isLandscape ? CGFloat(0) : CGFloat(52) + bottomInset
            let videoHeight = max(CGFloat(1), size.height - episodeBarHeight)

            ZStack {
                Color.black.ignoresSafeArea()

                VStack(spacing: 0) {
                    videoArea(
                        size: CGSize(width: size.width, height: videoHeight),
                        isLandscape: isLandscape,
                        topInset: topInset,
                        horizontalInset: horizontalInset,
                        bottomInset: isLandscape ? max(bottomInset, 10) : CGFloat(10)
                    )
                    .frame(width: size.width, height: videoHeight)

                    if !isLandscape {
                        episodeBar(bottomInset: bottomInset)
                            .frame(width: size.width, height: episodeBarHeight)
                    }
                }
                .frame(width: size.width, height: size.height)

                if showEpisodes && !isLandscape {
                    episodeDrawerOverlay(size: size, bottomInset: bottomInset)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .zIndex(20)
                }

                if showMoreMenu {
                    moreMenuOverlay(
                        size: size,
                        topInset: topInset,
                        horizontalInset: horizontalInset,
                        bottomInset: bottomInset
                    )
                    .transition(.opacity)
                    .zIndex(30)
                }

                if showCast {
                    TVHandoffView(onDismiss: {
                        withAnimation(.easeOut(duration: 0.18)) { showCast = false }
                    })
                    .environmentObject(model)
                    .environmentObject(player)
                    .transition(.opacity)
                    .zIndex(40)
                }
            }
            .frame(width: size.width, height: size.height)
            .background(Color.black)
        }
        .ignoresSafeArea()
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
        .onAppear {
            controlsVisible = true
            lastNonNilEpisodeID = player.currentEpisode?.id
            let playerManager = player
            pictureInPicture.onActiveStateChanged = { [weak playerManager] active in
                Task { @MainActor [weak playerManager] in
                    playerManager?.setAVPlayerPictureInPictureActive(active)
                }
            }
            playerManager.setAVPlayerPictureInPictureActive(pictureInPicture.isActive)
            player.reportDanmakuOverlayGateDiagnostic(
                "reason=player-screen-appeared,videoRect=\(Int(playerVideoRect.width))x\(Int(playerVideoRect.height))," +
                "episode=\(player.currentEpisode?.number ?? 0),enabled=\(player.showDanmaku)"
            )
            scheduleAutoHide()
            clearCommittedIncomingFrameIfReady()
        }
        .onDisappear {
            player.reportDanmakuOverlayGateDiagnostic("reason=player-screen-disappeared")
            cancelTransitionWaitTask()
            episodeTransitionGeneration += 1
            autoHideTask?.cancel()
            statusMessageTask?.cancel()
            statusMessageTask = nil
            seekAutoHideTask?.cancel()
            seekAutoHideTask = nil
            holdSpeedTask?.cancel()
            player.endVideoFrameCapture()
            holdSpeedTask = nil
            if player.doubleSpeedState == .held {
                player.endHold(direction: .none)
            }
            gestureStartPoint = nil
            gestureMode = .idle
            holdStartedLocked = false
            holdSwipeDirection = .none
            seekThumbnail.cancel()
            if !pictureInPicture.isActive && !player.isCustomSampleBufferPiPActive {
                sleepTimerTask?.cancel()
            }
            PlayerOrientationPolicy.reset()
        }
        .onChange(of: player.handoffOverlayDismissGeneration) { _ in
            showCast = false
            showEpisodes = false
            showMoreMenu = false
        }
        .onChange(of: player.isPlaying) { playing in
            if playing {
                clearCommittedIncomingFrameIfReady()
                if shouldSuppressAutoNextChrome {
                    autoHideTask?.cancel()
                    controlsVisible = false
                    hideChromeAfterEpisodeChange = false
                    if !player.isLoading {
                        player.consumeAutoNextChromeSuppression()
                    }
                } else if controlsVisible || hideChromeAfterEpisodeChange {
                    scheduleAutoHide()
                }
            } else {
                autoHideTask?.cancel()
                if shouldSuppressAutoNextChrome {
                    controlsVisible = false
                    hideChromeAfterEpisodeChange = false
                } else if !player.isSeamlessStandbyPromoting {
                    withAnimation(.easeInOut(duration: 0.18)) { controlsVisible = true }
                }
            }
        }
        .onChange(of: player.errorMessage) { error in
            if let error, !error.isEmpty {
                player.consumeAutoNextChromeSuppression()
            }
        }
        .onChange(of: pictureInPicture.failureMessage) { message in
            if let message { flashMessage(message) }
        }
        .onChange(of: pictureInPicture.isActive) { active in
            player.setAVPlayerPictureInPictureActive(active)
        }
        .onChange(of: dualLocked) { locked in
            if locked {
                controlsVisible = true
                autoHideTask?.cancel()
            } else {
                scheduleAutoHide()
            }
        }
        .onChange(of: player.isLoading) { loading in
            if loading {
                isVideoFrameReady = false
            } else {
                clearCommittedIncomingFrameIfReady()
                // Only consume after loading has settled into playback, never when
                // AVPlayer is still waiting or the transition deliberately starts paused.
                if shouldSuppressAutoNextChrome && player.isPlaying {
                    autoHideTask?.cancel()
                    controlsVisible = false
                    hideChromeAfterEpisodeChange = false
                    player.consumeAutoNextChromeSuppression()
                }
            }
            evaluateDanmakuOverlayGate(trigger: loading ? "loading-started" : "loading-finished")
        }
        .onChange(of: player.firstFrameCommitted) { committed in
            if committed {
                isVideoFrameReady = true
                clearCommittedIncomingFrameIfReady()
            }
            evaluateDanmakuOverlayGate(trigger: "first-frame-committed-\(committed)")
        }
        .onChange(of: player.videoPresentationAttached) { attached in
            evaluateDanmakuOverlayGate(trigger: attached ? "window-attached" : "window-detached")
        }
        .onChange(of: player.videoPresentationBoundsValid) { valid in
            evaluateDanmakuOverlayGate(trigger: "video-bounds-\(valid)")
        }
        .onChange(of: player.videoPresentationLayoutCommitted) { committed in
            evaluateDanmakuOverlayGate(trigger: "layout-transaction-\(committed)")
        }
        .onChange(of: isEpisodeTransitioning) { transitioning in
            evaluateDanmakuOverlayGate(trigger: transitioning ? "episode-transition-started" : "episode-transition-finished")
        }
        .onChange(of: waitingForCommittedFrame) { waiting in
            evaluateDanmakuOverlayGate(trigger: waiting ? "waiting-for-committed-frame" : "committed-frame-cleared")
        }
        .onChange(of: player.currentEpisode?.id) { newEpisodeID in
            if let expectedTargetID = committedTargetEpisodeID,
               let newEpisodeID,
               newEpisodeID != expectedTargetID {
                // A picker/autoplay/session switch superseded the swipe target.
                cancelTransitionWaitTask()
                episodeTransitionGeneration += 1
            }
            let isAutomaticEpisodeChange = player.lastTransitionWasAuto &&
                lastNonNilEpisodeID != nil &&
                newEpisodeID != nil &&
                lastNonNilEpisodeID != newEpisodeID
            let suppressAutoChrome = isAutomaticEpisodeChange &&
                model.playbackLab.config.suppressControlsOnAutoNext
            if let newEpisodeID {
                if let previousID = lastNonNilEpisodeID, previousID != newEpisodeID {
                    hideChromeAfterEpisodeChange = !suppressAutoChrome
                }
                lastNonNilEpisodeID = newEpisodeID
            }
            if sleepChoice == .episodeEnd {
                sleepChoice = .off
                player.setStopAtEpisodeEnd(false)
            }
            selectedEpisodeRange = currentEpisodeRange(for: player.currentEpisode?.number ?? 1)
            autoHideTask?.cancel()
            if suppressAutoChrome {
                controlsVisible = false
                hideChromeAfterEpisodeChange = false
            } else {
                controlsVisible = true
                if player.isPlaying { scheduleAutoHide() }
            }
            if isAutomaticEpisodeChange &&
                (!model.playbackLab.config.suppressControlsOnAutoNext ||
                 (player.isPlaying && !player.isLoading)) {
                player.consumeAutoNextChromeSuppression()
            }
            clearCommittedIncomingFrameIfReady()
            evaluateDanmakuOverlayGate(trigger: "episode-identity-changed")
        }
        .onChange(of: player.sleepTimerDidFire) { didFire in
            guard didFire else { return }
            sleepChoice = .off
            flashMessage("本集播放结束，已按定时设置暂停")
            player.setStopAtEpisodeEnd(false)
        }
        .onChange(of: player.playbackSessionGeneration) { _ in
            evaluateDanmakuOverlayGate(trigger: "playback-session-changed")
        }
        .onChange(of: player.presentationEngineID) { _ in
            evaluateDanmakuOverlayGate(trigger: "active-engine-established")
        }
        .onChange(of: player.presentationSessionID) { _ in
            evaluateDanmakuOverlayGate(trigger: "presentation-session-bound")
        }
        .onChange(of: showMoreMenu) { shown in
            if shown {
                controlsVisible = true
                autoHideTask?.cancel()
            } else {
                scheduleAutoHide()
            }
        }
        .onChange(of: showEpisodes) { shown in
            if shown {
                controlsVisible = true
                autoHideTask?.cancel()
            } else {
                scheduleAutoHide()
            }
        }
        .onChange(of: showCast) { shown in
            if shown {
                controlsVisible = true
                autoHideTask?.cancel()
            } else {
                scheduleAutoHide()
            }
        }
        .onChange(of: updateAlertPresented) { shown in
            if shown {
                controlsVisible = true
                autoHideTask?.cancel()
            } else {
                scheduleAutoHide()
            }
        }
        .alert(isPresented: $updateAlertPresented) {
            if updateAvailable, let url = updateReleaseURL {
                return Alert(
                    title: Text(updateAlertTitle),
                    message: Text(updateAlertMessage),
                    primaryButton: .default(Text("查看发布页")) {
                        UIApplication.shared.open(url, options: [:], completionHandler: nil)
                    },
                    secondaryButton: .cancel(Text("稍后"))
                )
            }
            return Alert(
                title: Text(updateAlertTitle),
                message: Text(updateAlertMessage),
                dismissButton: .default(Text("知道了"))
            )
        }
    }

    private var currentDanmakuGateConditions: DanmakuOverlayGateConditions {
        DanmakuOverlayGateConditions(
            enabled: player.showDanmaku,
            firstFrameCommitted: player.firstFrameCommitted,
            viewAttached: player.videoPresentationAttached,
            boundsValid: player.videoPresentationBoundsValid,
            layoutCommitted: player.videoPresentationLayoutCommitted,
            loading: player.isLoading,
            episodeTransitioning: isEpisodeTransitioning || waitingForCommittedFrame,
            sessionMatches: player.presentationSessionID == player.playbackSessionGeneration &&
                player.presentationEngineID == player.activePlaybackEngineID,
            episodeMatches: player.presentationEpisodeID == player.currentEpisode?.id,
            generationMatches: player.presentationGeneration == player.playbackSessionGeneration &&
                player.presentationIdentityMatchesCurrentPlayback
        )
    }

    private var danmakuOverlayGateIsOpen: Bool {
        DanmakuOverlayGatePolicy.evaluate(currentDanmakuGateConditions) == .open
    }

    private func evaluateDanmakuOverlayGate(trigger: String) {
        let conditions = currentDanmakuGateConditions
        let decision = DanmakuOverlayGatePolicy.evaluate(conditions)
        let state: String
        switch decision {
        case .open:
            state = "open"
        case let .closed(reason):
            state = "closed:\(reason)"
        }
        player.reportDanmakuOverlayGateDiagnostic(
            "trigger=\(trigger),state=\(state),enabled=\(conditions.enabled)," +
            "firstFrameCommitted=\(conditions.firstFrameCommitted),viewAttached=\(conditions.viewAttached)," +
            "boundsValid=\(conditions.boundsValid),layoutCommitted=\(conditions.layoutCommitted)," +
            "loading=\(conditions.loading),episodeTransitioning=\(conditions.episodeTransitioning)," +
            "sessionID=\(player.playbackSessionGeneration),presentationSessionID=\(player.presentationSessionID)," +
            "episodeID=\(player.currentEpisode?.id ?? "none"),presentationEpisodeID=\(player.presentationEpisodeID ?? "none")," +
            "generation=\(player.playbackSessionGeneration),presentationGeneration=\(player.presentationGeneration)," +
            "engineID=\(player.activePlaybackEngineID),presentationEngineID=\(player.presentationEngineID ?? "none")"
        )
    }

    private func aspectFitVideoRect(in boundsSize: CGSize, presentationSize: CGSize?) -> CGRect {
        guard let presentationSize,
              presentationSize.width.isFinite,
              presentationSize.height.isFinite,
              presentationSize.width > 0,
              presentationSize.height > 0,
              boundsSize.width.isFinite,
              boundsSize.height.isFinite,
              boundsSize.width > 1,
              boundsSize.height > 1 else {
            return .zero
        }

        let videoAspect = presentationSize.width / presentationSize.height
        let boundsAspect = boundsSize.width / boundsSize.height
        guard videoAspect.isFinite, videoAspect > 0,
              boundsAspect.isFinite, boundsAspect > 0 else {
            return .zero
        }

        if boundsAspect > videoAspect {
            let width = boundsSize.height * videoAspect
            return CGRect(x: (boundsSize.width - width) / 2, y: 0, width: width, height: boundsSize.height)
        } else {
            let height = boundsSize.width / videoAspect
            return CGRect(x: 0, y: (boundsSize.height - height) / 2, width: boundsSize.width, height: height)
        }
    }

    private func reportDanmakuNotMountedIfNeeded(
        effectiveVideoRect: CGRect,
        usesAVPlayer: Bool,
        presentationSize: CGSize?,
        sessionID: Int,
        episodeID: String,
        engineID: String,
        presentationGeneration: Int,
        danmakuGeneration: Int
    ) {
        guard danmakuOverlayGateIsOpen,
              !(effectiveVideoRect.width > 1 && effectiveVideoRect.height > 1) else { return }

        let reason: String
        if usesAVPlayer {
            reason = "video-rect-invalid"
        } else if presentationSize == nil {
            reason = "custom-presentation-size-missing"
        } else {
            reason = "custom-presentation-size-invalid"
        }

        let rectDescription = "\(Int(effectiveVideoRect.width.rounded()))x\(Int(effectiveVideoRect.height.rounded()))"
        DispatchQueue.main.async {
            guard self.player.isCurrentPlaybackPresentation(
                      sessionID: sessionID,
                      episodeID: episodeID,
                      engineID: engineID,
                      presentationGeneration: presentationGeneration
                  ),
                  self.player.danmakuGeneration == danmakuGeneration,
                  self.danmakuOverlayGateIsOpen else { return }
            self.player.reportDanmakuRenderDiagnostic(
                "not-mounted:notMountedReason=\(reason),effectiveVideoRect=\(rectDescription)," +
                "sessionID=\(sessionID),episodeID=\(episodeID),engineID=\(engineID)," +
                "generation=\(danmakuGeneration)"
            )
        }
    }

    private func videoArea(
        size: CGSize,
        isLandscape: Bool,
        topInset: CGFloat,
        horizontalInset: CGFloat,
        bottomInset: CGFloat
    ) -> some View {
        let portraitDanmakuTop = topInset + 88
        let portraitDanmakuBandHeight: CGFloat = 96
        let usesAVPlayerPresentation = player.activePlaybackUsesAVPlayer
        let effectiveVideoRect: CGRect
        if usesAVPlayerPresentation {
            effectiveVideoRect = playerVideoRect
        } else {
            effectiveVideoRect = aspectFitVideoRect(
                in: size,
                presentationSize: player.sampleBufferPresentationSize
            )
        }
        let portraitDanmakuCanSitAboveVideo =
            effectiveVideoRect.minY >= portraitDanmakuTop + portraitDanmakuBandHeight
        let portraitDanmakuOverlayHeight = portraitDanmakuCanSitAboveVideo
            ? portraitDanmakuBandHeight
            : min(portraitDanmakuBandHeight, effectiveVideoRect.height)
        let portraitDanmakuOverlayTop = min(
            max(effectiveVideoRect.minY, portraitDanmakuTop),
            effectiveVideoRect.maxY - portraitDanmakuOverlayHeight
        )
        let portraitDanmakuOverlayCenterY = portraitDanmakuCanSitAboveVideo
            ? effectiveVideoRect.minY - portraitDanmakuBandHeight / 2
            : portraitDanmakuOverlayTop + portraitDanmakuOverlayHeight / 2
        let presentationSessionID = player.playbackSessionGeneration
        let presentationGeneration = player.presentationGeneration
        let presentationEpisodeID = player.currentEpisode?.id ?? ""
        let presentationEngineID = player.activePlaybackEngineID
        let presentationDanmakuGeneration = player.danmakuGeneration

        let liveVideoOffsetY: CGFloat = isEpisodeTransitioning
            ? CGFloat(transitionDirection) * size.height + swipeOffset
            : swipeOffset

        return ZStack {
            // Neighboring still and current video follow the finger in lockstep.
            if !isEpisodeTransitioning && swipeOffset > 0 && player.currentIndex > 0 {
                episodePreviewSurface(
                    cgImage: player.previousEpisodePreview,
                    episodeNumber: player.currentEpisodes[player.currentIndex - 1].number,
                    size: size
                )
                .offset(y: -size.height + swipeOffset)
                .allowsHitTesting(false)
            }

            if !isEpisodeTransitioning &&
               swipeOffset < 0 &&
               player.currentIndex + 1 < player.currentEpisodes.count {
                episodePreviewSurface(
                    cgImage: player.nextEpisodePreview,
                    episodeNumber: player.currentEpisodes[player.currentIndex + 1].number,
                    size: size
                )
                .offset(y: size.height + swipeOffset)
                .allowsHitTesting(false)
            }

            // One stable representable: move its slot without rebuilding the
            // AVPlayerLayer, PiP attachment or the synchronized danmaku player.
            PlayerLayerSurface(
                player: player.avPlayer,
                pictureInPicture: pictureInPicture,
                sampleBufferDisplayLayer: player.sampleBufferDisplayLayer,
                standbySampleBufferDisplayLayer: player.standbySampleBufferDisplayLayer,
                sampleBufferPresentationSize: player.sampleBufferPresentationSize,
                sessionID: presentationSessionID,
                presentationGeneration: presentationGeneration,
                episodeID: presentationEpisodeID,
                engineID: presentationEngineID,
                usesAVPlayer: usesAVPlayerPresentation,
                isLoading: player.isLoading,
                hasEnqueuedFirstFrame: { player.activePlaybackHasEnqueuedFirstFrame },
                onPresentationStateChange: { attached, bounds, layoutCommitted in
                    guard player.isCurrentPlaybackPresentation(
                        sessionID: presentationSessionID,
                        episodeID: presentationEpisodeID,
                        engineID: presentationEngineID,
                        presentationGeneration: presentationGeneration
                    ) else { return }
                    player.updateVideoPresentationState(
                        attached: attached,
                        bounds: bounds,
                        layoutCommitted: layoutCommitted,
                        sessionID: presentationSessionID,
                        episodeID: presentationEpisodeID,
                        engineID: presentationEngineID,
                        presentationGeneration: presentationGeneration
                    )
                    evaluateDanmakuOverlayGate(trigger: attached ? "window-attach-or-layout" : "window-detach")
                },
                onDisplayTick: { player.displayTick(refreshRate: $0) },
                onDisplayFailure: { detail in
                    Task { @MainActor in
                        await player.fallbackToAVPlayer(
                            reason: detail,
                            routeReason: .customEngineInitializationFailed
                        )
                    }
                },
                onReadyForDisplay: { ready in
                    guard player.isCurrentPlaybackPresentation(
                        sessionID: presentationSessionID,
                        episodeID: presentationEpisodeID,
                        engineID: presentationEngineID,
                        presentationGeneration: presentationGeneration
                    ) else { return }
                    guard ready else {
                        if player.sampleBufferDisplayLayer == nil { isVideoFrameReady = false }
                        return
                    }
                    player.commitPlaybackFirstFrame(
                        sessionID: presentationSessionID,
                        episodeID: presentationEpisodeID,
                        engineID: presentationEngineID,
                        presentationGeneration: presentationGeneration,
                        source: usesAVPlayerPresentation
                            ? "AVPlayerLayer.isReadyForDisplay"
                            : "AVSampleBufferDisplayLayer.composite-commit"
                    )
                    isVideoFrameReady = true
                    clearCommittedIncomingFrameIfReady()
                    evaluateDanmakuOverlayGate(trigger: "first-frame-readiness-callback")
                },
                onVideoRectChange: { rect in
                    guard player.isCurrentPlaybackPresentation(
                        sessionID: presentationSessionID,
                        episodeID: presentationEpisodeID,
                        engineID: presentationEngineID,
                        presentationGeneration: presentationGeneration
                    ) else { return }
                    let rectIsValid = rect.width > 1 && rect.height > 1
                    evaluateDanmakuOverlayGate(trigger: "video-layout")
                    let gateReason: String
                    if !player.showDanmaku {
                        gateReason = "disabled"
                    } else if isEpisodeTransitioning {
                        gateReason = "episode-transition"
                    } else if waitingForCommittedFrame {
                        gateReason = "waiting-for-committed-frame"
                    } else if !rectIsValid {
                        gateReason = "video-rect-invalid"
                    } else if isLandscape {
                        gateReason = "eligible-landscape"
                    } else if effectiveVideoRect.minY >= portraitDanmakuTop + portraitDanmakuBandHeight {
                        gateReason = "eligible-portrait-above-video"
                    } else {
                        gateReason = "eligible-portrait-inside-video-top"
                    }
                    player.reportDanmakuOverlayGateDiagnostic(
                        "reason=\(gateReason),orientation=\(isLandscape ? "landscape" : "portrait")," +
                        "rect=\(Int(rect.width.rounded()))x\(Int(rect.height.rounded()))@\(Int(rect.minX.rounded())),\(Int(rect.minY.rounded()))," +
                        "portraitThreshold=\(Int((portraitDanmakuTop + portraitDanmakuBandHeight).rounded()))," +
                        "episode=\(player.currentEpisode?.number ?? 0),loading=\(player.isLoading)"
                    )
                    guard rectIsValid else {
                        if playerVideoRect != .zero { playerVideoRect = .zero }
                        return
                    }
                    if abs(playerVideoRect.minX - rect.minX) > 1 ||
                       abs(playerVideoRect.minY - rect.minY) > 1 ||
                       abs(playerVideoRect.width - rect.width) > 1 ||
                       abs(playerVideoRect.height - rect.height) > 1 {
                        playerVideoRect = rect
                    }
                }
            )
            .frame(width: size.width, height: size.height)
            .position(x: size.width / 2, y: size.height / 2)
            .offset(y: liveVideoOffsetY)
            .onAppear {
                reportDanmakuNotMountedIfNeeded(
                    effectiveVideoRect: effectiveVideoRect,
                    usesAVPlayer: usesAVPlayerPresentation,
                    presentationSize: player.sampleBufferPresentationSize,
                    sessionID: presentationSessionID,
                    episodeID: presentationEpisodeID,
                    engineID: presentationEngineID,
                    presentationGeneration: presentationGeneration,
                    danmakuGeneration: presentationDanmakuGeneration
                )
            }
            .onChange(of: effectiveVideoRect) { _ in
                reportDanmakuNotMountedIfNeeded(
                    effectiveVideoRect: effectiveVideoRect,
                    usesAVPlayer: usesAVPlayerPresentation,
                    presentationSize: player.sampleBufferPresentationSize,
                    sessionID: presentationSessionID,
                    episodeID: presentationEpisodeID,
                    engineID: presentationEngineID,
                    presentationGeneration: presentationGeneration,
                    danmakuGeneration: presentationDanmakuGeneration
                )
            }
            .onChange(of: danmakuOverlayGateIsOpen) { _ in
                reportDanmakuNotMountedIfNeeded(
                    effectiveVideoRect: effectiveVideoRect,
                    usesAVPlayer: usesAVPlayerPresentation,
                    presentationSize: player.sampleBufferPresentationSize,
                    sessionID: presentationSessionID,
                    episodeID: presentationEpisodeID,
                    engineID: presentationEngineID,
                    presentationGeneration: presentationGeneration,
                    danmakuGeneration: presentationDanmakuGeneration
                )
            }

            // Incoming first-frame or poster cover moves in with the live layer.
            if waitingForCommittedFrame, let targetNumber = incomingEpisodeNumber {
                episodePreviewSurface(
                    cgImage: incomingTransitionFrame,
                    episodeNumber: targetNumber,
                    size: size
                )
                .offset(y: liveVideoOffsetY)
                .allowsHitTesting(false)
                .zIndex(2)
            }

            // Keep a still of the old episode in its departing slot.
            if isEpisodeTransitioning, let oldNumber = outgoingEpisodeNumber {
                episodePreviewSurface(
                    cgImage: outgoingTransitionFrame,
                    episodeNumber: oldNumber,
                    size: size
                )
                .offset(y: swipeOffset)
                .allowsHitTesting(false)
                .zIndex(3)
            }

            // Danmaku follows the current frame during a finger drag. It is
            // hidden as soon as the transition commits, avoiding old comments
            // being painted over the incoming episode.
            if danmakuOverlayGateIsOpen &&
               effectiveVideoRect.width > 1 && effectiveVideoRect.height > 1 {
                if isLandscape {
                    DanmakuOverlay(
                        player: player,
                        clockIdentity: ObjectIdentifier(player.playbackMediaClock),
                        engineID: player.activePlaybackEngineID,
                        sessionID: player.playbackSessionGeneration,
                        episodeID: player.currentEpisode?.id ?? "",
                        generation: player.danmakuGeneration,
                        revision: player.danmakuRevision,
                        showDanmaku: player.showDanmaku
                    )
                        .frame(width: effectiveVideoRect.width, height: effectiveVideoRect.height)
                        .position(x: effectiveVideoRect.midX, y: effectiveVideoRect.midY)
                        .offset(y: swipeOffset)
                        .allowsHitTesting(false)
                        .onAppear { player.reportDanmakuRenderDiagnostic("overlay-container-mounted,orientation=landscape") }
                        .onDisappear { player.reportDanmakuRenderDiagnostic("overlay-container-disappeared,orientation=landscape") }
                } else {
                    DanmakuOverlay(
                        player: player,
                        clockIdentity: ObjectIdentifier(player.playbackMediaClock),
                        engineID: player.activePlaybackEngineID,
                        sessionID: player.playbackSessionGeneration,
                        episodeID: player.currentEpisode?.id ?? "",
                        generation: player.danmakuGeneration,
                        revision: player.danmakuRevision,
                        showDanmaku: player.showDanmaku
                    )
                        .frame(width: effectiveVideoRect.width, height: portraitDanmakuOverlayHeight)
                        .position(
                            x: effectiveVideoRect.midX,
                            y: portraitDanmakuOverlayCenterY
                        )
                        .offset(y: swipeOffset)
                        .allowsHitTesting(false)
                        .onAppear {
                            let placement = portraitDanmakuCanSitAboveVideo ? "above-video" : "inside-video-top"
                            player.reportDanmakuRenderDiagnostic(
                                "overlay-container-mounted,orientation=portrait,placement=\(placement)"
                            )
                        }
                        .onDisappear { player.reportDanmakuRenderDiagnostic("overlay-container-disappeared,orientation=portrait") }
                }
            }
            Color.clear
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .updating($isVideoTouchActive) { _, touching, _ in
                            touching = true
                        }
                        .onChanged { value in
                            handleVideoGestureChanged(value, size: size)
                        }
                        .onEnded { value in
                            handleVideoGestureEnded(value, size: size)
                        }
                )
                .onChange(of: isVideoTouchActive) { touching in
                    if !touching { cancelInterruptedVideoGesture() }
                }
                .allowsHitTesting(!dualLocked && !player.isLoading && !isEpisodeTransitioning)

            if let target = seekGestureTarget ?? (isScrubbing ? scrubPosition : nil) {
                seekGesturePreview(target: target, start: seekGestureStart)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .allowsHitTesting(false)
                    .zIndex(3)
            }

            if !isEpisodeTransitioning && !waitingForCommittedFrame &&
               !player.isSeamlessStandbyPromoting &&
               (player.isLoading || (player.currentEpisode != nil && !isVideoFrameReady)) {
                Color.black
                    .frame(width: size.width, height: size.height)
                    .overlay {
                        VStack(spacing: 10) {
                            ProgressView().tint(.white)
                            Text("正在准备视频画面…")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(.white.opacity(0.82))
                        }
                    }
                    .allowsHitTesting(true)
                    .zIndex(3)
            }

            if waitingForCommittedFrame && !isEpisodeTransitioning && player.isLoading {
                ProgressView()
                    .tint(.white)
                    .padding(11)
                    .background(Color.black.opacity(0.45), in: Circle())
                    .frame(width: size.width, height: size.height)
                    .allowsHitTesting(false)
                    .zIndex(3)
            }
            if gestureMode == .holding {
                doubleSpeedHoldOverlay(
                    size: size,
                    isLandscape: isLandscape,
                    bottomInset: bottomInset
                )
                .frame(width: size.width, height: size.height, alignment: .bottom)
                .allowsHitTesting(false)
                .zIndex(6)
            }

            if player.doubleSpeedState == .locked && gestureMode != .holding {
                HStack(spacing: 5) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 10, weight: .semibold))
                    Text("2× 已锁定")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundColor(.white.opacity(0.92))
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.52), in: Capsule())
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, topInset + (isLandscape ? 54 : 88))
                .allowsHitTesting(false)
                .zIndex(6)
            }

            if diagnosticsVisible && gestureMode != .holding {
                playbackDiagnosticsOverlay(
                    horizontalInset: horizontalInset,
                    topInset: topInset,
                    isLandscape: isLandscape
                )
                .zIndex(2)
            }

            if shouldShowChrome {
                topBar(
                    size: size,
                    isLandscape: isLandscape,
                    topInset: topInset,
                    horizontalInset: horizontalInset
                )
                .frame(width: size.width, height: size.height, alignment: .top)
                .zIndex(4)

                pictureInPictureButton
                    .frame(width: 44, height: 44)
                    .position(
                        x: horizontalInset + 38 + 22,
                        y: topInset + 48 + 22
                    )
                    .zIndex(5)

                Button {
                    autoHideTask?.cancel()
                    showCast = true
                } label: {
                    TVHandoffGlyph()
                        .frame(width: 22, height: 22)
                        .frame(width: 44, height: 44)
                        .background(Color.black.opacity(0.62), in: Circle())
                        .overlay(Circle().stroke(Color.white.opacity(0.20), lineWidth: 1))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("局域网电视投屏")
                .position(x: horizontalInset + 38 + 76, y: topInset + 48 + 22)
                .zIndex(5)

                if !player.isPlaying && isVideoFrameReady &&
                   !(isScrubbing || seekGestureTarget != nil || gestureMode == .holding || player.isLoading) {
                    Button {
                        autoHideTask?.cancel()
                        hideChromeAfterEpisodeChange = false
                        withAnimation(.easeOut(duration: 0.16)) {
                            controlsVisible = false
                        }
                        player.togglePlayback()
                    } label: {
                        RoundedPlayTriangle(cornerRatio: 0.18)
                            .fill(Color.white.opacity(0.86))
                            .frame(width: 54, height: 54)
                            .shadow(color: .black.opacity(0.24), radius: 10, x: 0, y: 2)
                            .offset(x: 3)
                            .frame(width: 88, height: 88)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("播放")
                    .position(x: size.width / 2, y: size.height / 2)
                    .transition(.opacity.combined(with: .scale(scale: 1.10)))
                    .zIndex(5)
                }

                bottomControls(size: size, bottomInset: bottomInset)
                    .frame(width: size.width)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .zIndex(4)
            }

            if dualLocked && isLandscape {
                Button {
                    toggleDualLock(isLandscape: isLandscape)
                } label: {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 42, height: 42)
                        .background(Color.black.opacity(0.55), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("解除触摸与方向锁定")
                .position(x: size.width - horizontalInset - 26, y: size.height / 2)
                .zIndex(8)
            }

            if hasStatusMessage {
                statusOverlay(size: size, bottomInset: bottomInset)
                    .zIndex(10)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .background(Color.black)
    }

    private var pictureInPictureButton: some View {
        Button {
            if player.isUsingCustomMP4Engine {
                guard player.startCustomSampleBufferPiP() else {
                    flashMessage("自研画中画当前尚未就绪，当前播放引擎保持不变")
                    return
                }
            } else {
                pictureInPicture.start {
                    flashMessage("画中画暂不可用，请等待视频开始播放")
                }
            }
            controlsVisible = true
            scheduleAutoHide()
        } label: {
            Image(systemName: "pip")
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 44, height: 44)
                .background(Color.black.opacity(0.62), in: Circle())
                .overlay(Circle().stroke(Color.white.opacity(0.20), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("画中画")
        .accessibilityHint("将视频缩小为系统浮动窗口")
    }

    private func topBar(
        size: CGSize,
        isLandscape: Bool,
        topInset: CGFloat,
        horizontalInset: CGFloat
    ) -> some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                HStack(spacing: 5) {
                    Button {
                        dismissPlayer()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 34, height: 40)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("返回剧集详情")

                    VStack(alignment: .leading, spacing: 2) {
                        Text(player.currentEpisode.map { "第\($0.number)集" } ?? "正在播放")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Text(player.currentTitle.isEmpty ? "贝小果播放器" : player.currentTitle)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.white.opacity(0.72))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: isLandscape ? 156 : .infinity, alignment: .leading)

                    Spacer(minLength: 2)

                    if isLandscape {
                        // Landscape actions all remain on one line at the upper-right.
                        HStack(spacing: 2) {
                            orientationLockButton()
                            rotateButton(isLandscape: true)
                            playbackRateButton()
                            AirPlayRouteButton {
                                Task { @MainActor in
                                    await player.fallbackToAVPlayer(
                                        reason: "AirPlay external playback requires AVPlayer",
                                        routeReason: .airPlayVideoRequiresAVPlayer
                                    )
                                }
                            }
                                .frame(width: 38, height: 42)
                                .accessibilityLabel("AirPlay")
                            moreOptionsButton()
                        }
                    } else {
                        // Portrait: rotation takes the old speed slot, so nothing crowds the notch.
                        HStack(spacing: 3) {
                            rotateButton(isLandscape: false)
                            AirPlayRouteButton {
                                Task { @MainActor in
                                    await player.fallbackToAVPlayer(
                                        reason: "AirPlay external playback requires AVPlayer",
                                        routeReason: .airPlayVideoRequiresAVPlayer
                                    )
                                }
                            }
                                .frame(width: 38, height: 42)
                                .accessibilityLabel("AirPlay")
                            moreOptionsButton()
                        }
                    }
                }
                .frame(height: 44)
                .padding(.horizontal, horizontalInset)

                if !isLandscape {
                    // Center the speed capsule directly below the AirPlay control.
                    HStack(spacing: 3) {
                        Spacer(minLength: 0)
                        playbackRateButton()
                            .padding(.trailing, 37)
                    }
                    .frame(height: 38)
                    .padding(.horizontal, horizontalInset)
                }
            }
            .padding(.top, topInset + 4)
            .background(
                LinearGradient(
                    colors: [Color.black.opacity(0.72), Color.black.opacity(0.24), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )

            if isLandscape {
                ClockBatteryPill()
                    .padding(.top, topInset + 8)
                    .frame(width: size.width, alignment: .top)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: size.width, height: topInset + (isLandscape ? 48 : 86), alignment: .top)
    }

    private func playbackRateButton() -> some View {
        Button {
            speedPanelOpenedFromMore = false
            morePage = .speed
            showMoreMenu = true
            revealControls()
        } label: {
            Text(playbackRateText(player.speed))
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundColor(.white)
                .frame(width: 42, height: 34)
                .background(Color.white.opacity(0.14), in: Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("播放倍速")
    }

    private func playbackSpeedSettingsPanel() -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("当前倍速")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.white.opacity(0.58))
                    Text(playbackRateText(player.speed))
                        .font(.system(size: 21, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .monospacedDigit()
                }

                Spacer(minLength: 8)

                HStack(spacing: 6) {
                    Button {
                        adjustPlaybackSpeed(by: -0.1)
                    } label: {
                        Image(systemName: "minus")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 27, height: 27)
                            .background(Color.white.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("降低 0.1 倍速")

                    Button {
                        adjustPlaybackSpeed(by: 0.1)
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 27, height: 27)
                            .background(Color.white.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("提高 0.1 倍速")
                }
            }

            Slider(
                value: Binding(
                    get: { PlaybackSpeedFormatter.decimalValue(player.speed) },
                    set: { player.selectSpeed(Float($0)) }
                ),
                in: 0.5...5.0,
                step: 0.1
            )
            .tint(accent)
            .accessibilityLabel("精细调整播放倍速")
            .accessibilityValue(Text(playbackRateText(player.speed)))

            HStack {
                Text("常用档位")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.white.opacity(0.72))
                Spacer()
                Text("每档 0.1× · 0.5–5.0×")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundColor(.white.opacity(0.42))
            }

            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3),
                spacing: 6
            ) {
                ForEach(commonPlaybackRates, id: \.self) { rate in
                    let selected = abs(player.speed - rate) < 0.001
                    Button {
                        player.selectSpeed(rate)
                        revealControls()
                    } label: {
                        Text(playbackRateText(rate))
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundColor(.white.opacity(selected ? 1.0 : 0.86))
                            .frame(maxWidth: .infinity)
                            .frame(height: 28)
                            .background(
                                selected ? accent.opacity(0.86) : Color.white.opacity(0.065),
                                in: Capsule()
                            )
                            .overlay(
                                Capsule().stroke(
                                    Color.white.opacity(selected ? 0.18 : 0.07),
                                    lineWidth: 1
                                )
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func adjustPlaybackSpeed(by delta: Float) {
        let currentStep = (Double(player.speed) * 10).rounded() / 10
        let nextSpeed = min(5.0, max(0.5, currentStep + Double(delta)))
        player.selectSpeed(Float(nextSpeed))
        revealControls()
    }

    private func moreOptionsButton() -> some View {
        Button {
            speedPanelOpenedFromMore = false
            morePage = .main
            showMoreMenu = true
        } label: {
            toolbarIcon("ellipsis")
        }
        .buttonStyle(.plain)
        .accessibilityLabel("更多播放器选项")
    }

    private func rotateButton(isLandscape: Bool) -> some View {
        Button {
            rotatePlayer(isLandscape: isLandscape)
        } label: {
            toolbarIcon("rotate.right")
        }
        .buttonStyle(.plain)
        .disabled(dualLocked)
        .opacity(dualLocked ? 0.42 : 1)
        .accessibilityLabel(isLandscape ? "切换为竖屏" : "切换为横屏")
    }

    private func orientationLockButton() -> some View {
        Button {
            toggleDualLock(isLandscape: true)
        } label: {
            toolbarIcon(dualLocked ? "lock.fill" : "lock.open")
                .foregroundColor(dualLocked ? Color(red: 0.96, green: 0.79, blue: 0.38) : .white)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(dualLocked ? "解除触摸与方向锁定" : "锁定触摸与屏幕方向")
    }

    private func toolbarIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 16, weight: .semibold))
            .foregroundColor(.white)
            .frame(width: 36, height: 42)
            .contentShape(Rectangle())
    }

    private func bottomControls(size: CGSize, bottomInset: CGFloat) -> some View {
        VStack(spacing: 5) {
            HStack(spacing: 12) {
                Button {
                    skip(by: -10)
                } label: {
                    Image(systemName: "gobackward.10")
                        .font(.system(size: 21, weight: .medium))
                        .foregroundColor(player.duration > 0 ? .white : .white.opacity(0.36))
                        .frame(width: 42, height: 38)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(player.duration <= 0)
                .accessibilityLabel("快退 10 秒")

                Text("\(clock(scrubPosition ?? player.position)) / \(clock(player.duration))")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundColor(.white.opacity(0.92))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Button {
                    skip(by: 10)
                } label: {
                    Image(systemName: "goforward.10")
                        .font(.system(size: 21, weight: .medium))
                        .foregroundColor(player.duration > 0 ? .white : .white.opacity(0.36))
                        .frame(width: 42, height: 38)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(player.duration <= 0)
                .accessibilityLabel("快进 10 秒")
            }

            timelineTrack()
                .frame(height: 28)
                .accessibilityElement()
                .accessibilityLabel("播放进度")
                .accessibilityValue("\(clock(scrubPosition ?? player.position)) / \(clock(player.duration))")
        }
        .padding(.horizontal, max(horizontalPadding(for: size.width), CGFloat(12)))
        .padding(.top, 24)
        .padding(.bottom, bottomInset + 6)
        .background(
            LinearGradient(
                colors: [.clear, Color.black.opacity(0.42), Color.black.opacity(0.76)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private func horizontalPadding(for width: CGFloat) -> CGFloat {
        width > 650 ? 26 : 12
    }

    private func timelineTrack() -> some View {
        GeometryReader { geometry in
            let duration = max(player.duration, 0.001)
            let raw = (scrubPosition ?? player.position) / duration
            let fraction = CGFloat(min(1, max(0, raw)))
            let fillWidth = geometry.size.width * fraction

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.28))
                    .frame(height: isScrubbing ? 4 : 3)

                Capsule()
                    .fill(accent)
                    .frame(width: max(0, fillWidth), height: isScrubbing ? 4 : 3)

                Circle()
                    .fill(accent)
                    .frame(width: isScrubbing ? 13 : 8, height: isScrubbing ? 13 : 8)
                    .offset(x: min(max(0, fillWidth - (isScrubbing ? 6.5 : 4)), geometry.size.width - (isScrubbing ? 13 : 8)))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { value in
                        guard player.duration > 0, geometry.size.width > 0 else { return }
                        if !isScrubbing {
                            scrubWasPlaying = player.isPlaying
                            seekGestureStart = player.position
                            isScrubbing = true
                            autoHideTask?.cancel()
                            if scrubWasPlaying { player.pausePlayback() }
                        }
                        let fraction = min(1, max(0, value.location.x / geometry.size.width))
                        scrubPosition = Double(fraction) * player.duration
                        if let target = scrubPosition { requestSeekThumbnail(at: target) }
                    }
                    .onEnded { value in
                        guard player.duration > 0, geometry.size.width > 0 else {
                            isScrubbing = false
                            scrubPosition = nil
                            return
                        }
                        let fraction = min(1, max(0, value.location.x / geometry.size.width))
                        let target = Double(fraction) * player.duration
                        let resume = scrubWasPlaying
                        scrubPosition = nil
                        isScrubbing = false
                        seekAndRestore(to: target, wasPlaying: resume)
                        if !resume { scheduleAutoHide() }
                    }
            )
        }
    }

    private func doubleSpeedHoldOverlay(
        size: CGSize,
        isLandscape: Bool,
        bottomInset: CGFloat
    ) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)

            DoubleSpeedHintPill(state: currentHoldPromptState)
                .padding(.bottom, 26)

            doubleSpeedSlimProgressBar()
                .padding(.horizontal, max(horizontalPadding(for: size.width), CGFloat(14)))
                .padding(.bottom, isLandscape ? 8 : 2)

            if isLandscape {
                DoubleSpeedBottomStatusView(rate: 2.0)
                    .frame(height: 36)
                    .padding(.bottom, max(bottomInset, 8))
            }
        }
    }

    private func doubleSpeedSlimProgressBar() -> some View {
        GeometryReader { geometry in
            let duration = player.duration.isFinite && player.duration > 0 ? player.duration : 0.001
            let position = player.position.isFinite ? player.position : 0
            let fraction = CGFloat(min(1, max(0, position / duration)))
            let fillWidth = geometry.size.width * fraction
            let dotSize: CGFloat = 6

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.24))
                    .frame(height: 2)

                Capsule()
                    .fill(Color.white.opacity(0.88))
                    .frame(width: max(0, fillWidth), height: 2)

                Circle()
                    .fill(Color.white)
                    .frame(width: dotSize, height: dotSize)
                    .offset(
                        x: min(
                            max(0, fillWidth - dotSize / 2),
                            max(0, geometry.size.width - dotSize)
                        )
                    )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: 12)
    }

    private func episodeBar(bottomInset: CGFloat) -> some View {
        VStack(spacing: 0) {
            if gestureMode == .holding {
                DoubleSpeedBottomStatusView(rate: 2.0)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(Color.black)
                    .transition(.opacity)
            } else {
                Button {
                    episodeDrawerExpanded = false
                    showEpisodes = true
                    controlsVisible = true
                    autoHideTask?.cancel()
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: "rectangle.grid.3x2")
                            .font(.system(size: 15, weight: .semibold))
                        Text("选集")
                            .font(.system(size: 14, weight: .semibold))
                        Text("·")
                            .foregroundColor(.white.opacity(0.45))
                        Text(player.currentEpisodes.isEmpty ? "分集列表" : "全\(player.currentEpisodes.count)集")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.white.opacity(0.76))
                        Spacer()
                        Image(systemName: "chevron.up")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white.opacity(0.76))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(Color(red: 0.10, green: 0.11, blue: 0.13))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("打开选集面板")
                .transition(.opacity)
            }

            Color.black.frame(height: bottomInset)
        }
        .background(Color.black)
        .animation(.easeInOut(duration: 0.15), value: gestureMode == .holding)
    }

    private func episodeDrawerOverlay(size: CGSize, bottomInset: CGFloat) -> some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.48)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { closeEpisodeDrawer() }

            episodeDrawer(size: size, bottomInset: bottomInset)
                .frame(
                    maxWidth: .infinity,
                    maxHeight: episodeDrawerExpanded
                        ? min(size.height * 0.90, CGFloat(780))
                        : min(size.height * 0.64, CGFloat(570)),
                    alignment: .bottom
                )
                .background(Color(red: 0.085, green: 0.09, blue: 0.105))
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(Color.white.opacity(0.07), lineWidth: 1)
                )
                .padding(.bottom, 0)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
        .ignoresSafeArea()
    }

    private func episodeDrawer(size: CGSize, bottomInset: CGFloat) -> some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Color.white.opacity(0.32))
                .frame(width: 38, height: 4)
                .padding(.top, 11)
                .padding(.bottom, 10)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 8)
                        .onEnded { value in
                            if value.translation.height < -42 {
                                withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                                    episodeDrawerExpanded = true
                                }
                            } else if value.translation.height > 50 {
                                if episodeDrawerExpanded {
                                    withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                                        episodeDrawerExpanded = false
                                    }
                                } else {
                                    closeEpisodeDrawer()
                                }
                            }
                        }
                )

            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(player.currentTitle.isEmpty ? "剧集选集" : player.currentTitle)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Text(player.currentEpisode.map { "正在播放第\($0.number)集" } ?? "选择要播放的剧集")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white.opacity(0.60))
                }
                Spacer()
                Button(action: closeEpisodeDrawer) {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white.opacity(0.86))
                        .frame(width: 34, height: 34)
                        .background(Color.white.opacity(0.10), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭选集")
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 12)

            if let album = player.currentAlbum, !album.seasons.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(album.seasons.sorted(by: { $0.index < $1.index }), id: \.seriesId) { season in
                            Button {
                                chooseSeason(seriesID: season.seriesId)
                            } label: {
                                Text("第\(season.index)季")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(player.currentSeriesID == season.seriesId ? .white : .white.opacity(0.70))
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 8)
                                    .background(
                                        player.currentSeriesID == season.seriesId
                                            ? accent.opacity(0.88)
                                            : Color.white.opacity(0.085),
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 18)
                }
                .padding(.bottom, 10)
            }

            if player.currentEpisodes.count > 50 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(0..<currentEpisodeRangeCount, id: \.self) { group in
                            let start = group * 50 + 1
                            let end = min(player.currentEpisodes.count, start + 49)
                            Button {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    selectedEpisodeRange = group
                                }
                            } label: {
                                Text("\(start)–\(end)集")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(selectedEpisodeRange == group ? .white : .white.opacity(0.66))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 7)
                                    .background(
                                        selectedEpisodeRange == group
                                            ? Color.white.opacity(0.18)
                                            : Color.white.opacity(0.055),
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 18)
                }
                .padding(.bottom, 8)
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 54), spacing: 8)],
                        spacing: 8
                    ) {
                        ForEach(episodesInSelectedRange) { row in
                            let index = row.index
                            let episode = row.episode
                            let selected = player.currentEpisode?.id == episode.id
                            Button {
                                guard episode.playable else { return }
                                player.playEpisode(at: index)
                                closeEpisodeDrawer()
                            } label: {
                                VStack(spacing: 3) {
                                    Text("\(episode.number)")
                                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                                    if selected {
                                        Text("播放中")
                                            .font(.system(size: 9, weight: .medium))
                                    }
                                }
                                .foregroundColor(selected ? .white : .white.opacity(episode.playable ? 0.88 : 0.28))
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(
                                    selected ? accent.opacity(0.88) : Color.white.opacity(0.065),
                                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .stroke(selected ? Color.white.opacity(0.28) : Color.white.opacity(0.035), lineWidth: 0.8)
                                )
                            }
                            .buttonStyle(.plain)
                            .disabled(!episode.playable)
                            .id(episode.id)
                            .accessibilityLabel(selected ? "第\(episode.number)集，正在播放" : "第\(episode.number)集")
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 3)
                    .padding(.bottom, max(bottomInset, CGFloat(16)))
                }
                .onAppear {
                    if let episode = player.currentEpisode {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                            proxy.scrollTo(episode.id, anchor: .center)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var episodesInSelectedRange: [PlayerEpisodeRow] {
        player.currentEpisodes.enumerated().compactMap { item in
            guard item.offset / 50 == selectedEpisodeRange else { return nil }
            return PlayerEpisodeRow(index: item.offset, episode: item.element)
        }
    }

    private func chooseSeason(seriesID: String) {
        guard seriesID != player.currentSeriesID else { return }
        Task { @MainActor in
            do {
                async let seriesRequest = model.fetchSeries(seriesID)
                async let episodesRequest = model.fetchEpisodes(seriesID)
                let (series, episodes) = try await (seriesRequest, episodesRequest)
                var album: Album?
                if series.isMultiSeason || !series.relatedAlbumId.isEmpty {
                    album = try? await model.fetchSeasons(seriesID)
                }
                guard !episodes.isEmpty else {
                    flashMessage("这一季暂时没有可播放分集")
                    return
                }
                await player.play(series: series, episodes: episodes, at: 0, resumeAt: 0, album: album)
                selectedEpisodeRange = 0
                controlsVisible = true
            } catch {
                flashMessage("切换季度失败：\(error.localizedDescription)")
            }
        }
    }

    private func closeEpisodeDrawer() {
        withAnimation(.spring(response: 0.30, dampingFraction: 0.88)) {
            showEpisodes = false
            episodeDrawerExpanded = false
        }
        scheduleAutoHide()
    }

    private func moreMenuOverlay(
        size: CGSize,
        topInset: CGFloat,
        horizontalInset: CGFloat,
        bottomInset: CGFloat
    ) -> some View {
        let maxPanelHeight = max(1, min(CGFloat(620), size.height - topInset - bottomInset - 58))
        return ZStack(alignment: .topTrailing) {
            Color.black.opacity(0.34)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { showMoreMenu = false }

            moreMenuPanel(maxHeight: maxPanelHeight)
                .frame(width: min(CGFloat(248), size.width - horizontalInset * 2))
                .background(Color(red: 0.09, green: 0.095, blue: 0.11))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.white.opacity(0.09), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.34), radius: 24, x: 0, y: 12)
                .padding(.top, topInset + 48)
                .padding(.trailing, horizontalInset)
                .padding(.bottom, bottomInset + 10)
        }
        .ignoresSafeArea()
    }

    private var moreMenuContentHeight: CGFloat {
        switch morePage {
        case .main:
            // Seven fixed rows plus one optional quality row, two section dividers,
            // and the small vertical inset around the body content.
            let rowCount = 7 + (player.availableDefinitions.isEmpty ? 0 : 1)
            let separatorHeight = CGFloat(1) + moreMenuSectionGap * 2
            return CGFloat(rowCount) * moreMenuRowHeight
                + separatorHeight * 2
                + moreMenuSectionGap * 2
        case .speed:
            return CGFloat(180)
        case .quality:
            return CGFloat(1 + player.availableDefinitions.count) * moreMenuChoiceRowHeight
                + moreMenuSectionGap * 2
        case .sleep:
            return CGFloat(6) * moreMenuChoiceRowHeight + moreMenuSectionGap * 2
        }
    }

    private func moreMenuPanel(maxHeight: CGFloat) -> some View {
        let fixedHeaderHeight = moreMenuHeaderHeight + 1
        let visibleBodyHeight = min(
            moreMenuContentHeight,
            max(0, maxHeight - fixedHeaderHeight)
        )
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                if morePage != .main && (morePage != .speed || speedPanelOpenedFromMore) {
                    Button {
                        morePage = .main
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 30, height: 30)
                            .background(Color.white.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("返回更多菜单")
                }

                Text(menuPageTitle)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(.white)

                Spacer()

                Button {
                    showMoreMenu = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.white.opacity(0.76))
                        .frame(width: 30, height: 30)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭更多菜单")
            }
            .padding(.horizontal, 14)
            .frame(height: moreMenuHeaderHeight)

            Divider()
                .overlay(Color.white.opacity(0.08))
                .frame(height: 1)

            ScrollView(.vertical, showsIndicators: moreMenuContentHeight > visibleBodyHeight) {
                VStack(spacing: 0) {
                    switch morePage {
                    case .main:
                        menuRow("倍速", systemImage: "speedometer", detail: playbackRateText(player.speed)) {
                            speedPanelOpenedFromMore = true
                            morePage = .speed
                        }

                        if !player.availableDefinitions.isEmpty {
                            menuRow(
                                "清晰度",
                                systemImage: "slider.horizontal.3",
                                detail: player.currentDefinition.isEmpty ? "自动" : player.currentDefinition
                            ) {
                                morePage = .quality
                            }
                        }

                        menuRow("定时关闭", systemImage: "moon.zzz", detail: sleepChoiceTitle) {
                            morePage = .sleep
                        }

                        Divider().overlay(Color.white.opacity(0.07))
                            .padding(.vertical, moreMenuSectionGap)

                        menuToggleRow(
                            "播放诊断信息",
                            systemImage: "waveform.path.ecg",
                            isOn: $diagnosticsVisible
                        )

                        menuRow("复制诊断信息", systemImage: "doc.on.doc") {
                            UIPasteboard.general.string = model.diagnosticReport(fallbackPlaybackReport: player.completePlaybackDiagnosticReport)
                            showMoreMenu = false
                            flashMessage("播放诊断信息已复制")
                        }

                        menuToggleRow(
                            "弹幕",
                            systemImage: "captions.bubble",
                            isOn: Binding(
                                get: { player.showDanmaku },
                                set: { player.chooseDanmaku($0) }
                            )
                        )

                        Divider().overlay(Color.white.opacity(0.07))
                            .padding(.vertical, moreMenuSectionGap)

                        let isSaved = player.currentSeriesID.map { model.isFavorite($0) } ?? false
                        menuRow(
                            isSaved ? "取消收藏" : "收藏这部剧",
                            systemImage: isSaved ? "star.slash" : "star"
                        ) {
                            guard let seriesID = player.currentSeriesID, !seriesID.isEmpty else {
                                showMoreMenu = false
                                return
                            }
                            model.toggleFavorite(
                                LibraryItem(
                                    seriesID: seriesID,
                                    title: player.currentTitle,
                                    coverURL: player.currentSeriesCoverURL,
                                    subtitle: player.currentSeriesSubtitle
                                )
                            )
                            showMoreMenu = false
                            flashMessage(isSaved ? "已取消收藏" : "已收藏这部剧")
                        }

                        menuRow("剧集详情", systemImage: "info.circle") {
                            showMoreMenu = false
                            dismissPlayer()
                        }

                        menuRow(
                            isCheckingForUpdates ? "正在检测更新…" : "检测更新",
                            systemImage: "arrow.clockwise"
                        ) {
                            showMoreMenu = false
                            Task { await checkForUpdates() }
                        }
                        .disabled(isCheckingForUpdates)

                    case .speed:
                        playbackSpeedSettingsPanel()

                    case .quality:
                        menuChoiceRow("自动 / 最佳", systemImage: "checkmark.circle", selected: player.currentDefinition.isEmpty) {
                            if let best = player.availableDefinitions.first {
                                player.changeQuality(to: best)
                            }
                            showMoreMenu = false
                            revealControls()
                        }
                        ForEach(player.availableDefinitions, id: \.self) { quality in
                            menuChoiceRow(
                                quality,
                                systemImage: player.currentDefinition == quality ? "checkmark.circle.fill" : "circle",
                                selected: player.currentDefinition == quality
                            ) {
                                player.changeQuality(to: quality)
                                showMoreMenu = false
                                revealControls()
                            }
                        }

                    case .sleep:
                        menuChoiceRow("关闭定时", systemImage: "moon", selected: sleepChoice == .off) {
                            chooseSleepTimer(.off)
                            showMoreMenu = false
                        }
                        menuChoiceRow("播完本集", systemImage: "moon.zzz", selected: sleepChoice == .episodeEnd) {
                            chooseSleepTimer(.episodeEnd)
                            showMoreMenu = false
                        }
                        ForEach([15, 30, 60, 90], id: \.self) { minutes in
                            menuChoiceRow(
                                "\(minutes) 分钟后",
                                systemImage: "clock",
                                selected: sleepChoice == .minutes(minutes)
                            ) {
                                chooseSleepTimer(.minutes(minutes))
                                showMoreMenu = false
                            }
                        }
                    }
                }
                .padding(.vertical, moreMenuSectionGap)
            }
            .frame(height: visibleBodyHeight)
        }
        .frame(height: fixedHeaderHeight + visibleBodyHeight)
    }

    private var menuPageTitle: String {
        switch morePage {
        case .main: return "更多"
        case .speed: return "倍速"
        case .quality: return "清晰度"
        case .sleep: return "定时关闭"
        }
    }

    private var sleepChoiceTitle: String {
        switch sleepChoice {
        case .off: return "关闭"
        case .episodeEnd: return "播完本集"
        case .minutes(let minutes): return "\(minutes) 分钟"
        }
    }

    private func menuRow(
        _ title: String,
        systemImage: String,
        detail: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(.white.opacity(0.86))
                    .frame(width: 23)
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if let detail {
                    Text(detail)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.white.opacity(0.56))
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.white.opacity(0.36))
            }
            .padding(.horizontal, 14)
            .frame(height: moreMenuRowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func menuChoiceRow(
        _ title: String,
        systemImage: String,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(selected ? accent : .white.opacity(0.78))
                    .frame(width: 23)
                Text(title)
                    .font(.system(size: 13, weight: selected ? .semibold : .medium))
                    .foregroundColor(.white)
                Spacer()
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(accent)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: moreMenuChoiceRowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func menuToggleRow(
        _ title: String,
        systemImage: String,
        isOn: Binding<Bool>
    ) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 11) {
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(.white.opacity(0.86))
                    .frame(width: 23)
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.white)
            }
        }
        .toggleStyle(SwitchToggleStyle(tint: accent))
        .padding(.horizontal, 14)
        .frame(height: moreMenuRowHeight)
    }

    private func statusOverlay(size: CGSize, bottomInset: CGFloat) -> some View {
        VStack {
            Spacer(minLength: 0)
            VStack(spacing: 9) {
                if player.isLoading {
                    ProgressView().tint(.white)
                    Text("正在加载视频…")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.white)
                } else if let error = player.errorMessage, !error.isEmpty {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 22))
                        .foregroundColor(.white)
                    Text(error)
                        .font(.system(size: 13, weight: .medium))
                        .multilineTextAlignment(.center)
                        .foregroundColor(.white)
                } else if let completion = player.completionMessage {
                    Text(completion)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white)
                } else if let statusMessage {
                    Text(statusMessage)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 13)
            .background(Color.black.opacity(0.66), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.horizontal, 28)
            .padding(.bottom, max(bottomInset + 34, CGFloat(60)))
            Spacer(minLength: 0)
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }

    private func playbackDiagnosticsOverlay(
        horizontalInset: CGFloat,
        topInset: CGFloat,
        isLandscape: Bool
    ) -> some View {
        let item = player.avPlayer.currentItem
        let bufferAhead = player.currentBufferAheadSeconds
        let bufferAheadText = bufferAhead.map { String(format: "%.1f 秒", $0) } ?? "未知（当前播放点无连续缓冲范围）"
        let fastForwardCapability = item.map {
            $0.status == .readyToPlay ? ($0.canPlayFastForward ? "是" : "否") : "未就绪"
        } ?? "无播放项目"
        let bufferEmpty = item.map {
            $0.status == .readyToPlay ? ($0.isPlaybackBufferEmpty ? "是" : "否") : "无播放项目"
        } ?? "无播放项目"
        let audioAlgorithm = player.isUsingCustomMP4Engine
            ? (player.playbackDiagnosticSnapshot().first(where: { $0.contains("audioTimePitchAlgorithm=") })?
                .components(separatedBy: "audioTimePitchAlgorithm=").last ?? "UNKNOWN")
            : (item.map { String(describing: $0.audioTimePitchAlgorithm) } ?? "UNKNOWN")
        let engineDiagnosticLines = player.playbackDiagnosticSnapshot().filter {
            $0.hasPrefix("customCodec=") ||
            $0.hasPrefix("customDecodeFPS=") ||
            $0.hasPrefix("decodedQueue=") ||
            $0.hasPrefix("hardwareCodecSupported=") ||
            $0.contains("audioTimePitchAlgorithm=") ||
            $0.hasPrefix("audioRendererStatus=") ||
            $0.hasPrefix("audioRendererError=") ||
            $0.hasPrefix("displayLayerStatus=") ||
            $0.hasPrefix("synchronizerTime=") ||
            $0.hasPrefix("AV_sync_offset_ms=")
        }
        let activeCacheText: String = {
            guard let progress = player.activeCacheProgress else { return "UNKNOWN（缓存进度不可用）" }
            return "\(progress.cachedBytes)/\(progress.totalBytes) bytes · complete=\(progress.isComplete)"
        }()
        let state: String = {
            if player.isLoading { return "加载中" }
            if player.isUsingCustomMP4Engine {
                return player.playbackIsActivelyPlaying ? "自研引擎播放中" : "自研引擎暂停"
            }
            if player.isPlaying { return "播放中" }
            if item?.isPlaybackLikelyToKeepUp == false { return "缓冲等待" }
            return "暂停"
        }()
        let latestAccess = item?.accessLog()?.events.last
        let waitingReason = player.isUsingCustomMP4Engine
            ? "UNKNOWN（SampleBuffer synchronizer 无 AVPlayer 等待原因）"
            : (player.avPlayer.reasonForWaitingToPlay.map { String(describing: $0) } ?? "无")

        return VStack(alignment: .leading, spacing: 4) {
            Text("播放诊断信息")
                .font(.system(size: 11, weight: .bold))
            Text("状态：\(state)　设定：\(playbackRateText(player.speed))　实际：\(String(format: "%.2f×", player.playbackMediaClock.rate))")
            Text("当前引擎：\(player.playbackEngineDiagnostic)")
            Text("自研引擎运行指标（渲染 FPS 指入队测量，不代表屏幕实际呈现 FPS）")
            ForEach(engineDiagnosticLines, id: \.self) { line in
                Text(line)
            }
            Text("画质：\(player.currentDefinition.isEmpty ? "自动" : player.currentDefinition)")
            Text("时间：\(clock(player.position)) / \(clock(player.duration))")
            Text("目标/实际倍速：\(playbackRateText(player.speed)) / \(PlaybackSpeedFormatter.text(player.playbackMediaClock.rate))")
            Text("缓冲余量：\(bufferAheadText)")
            Text("AVPlayer 回退能力 canPlayFastForward：\(fastForwardCapability)")
            Text("AVPlayer 回退缓冲 isPlaybackBufferEmpty：\(bufferEmpty)")
            Text("音频变速算法：\(audioAlgorithm)")
            Text("AVPlayer 回退自动等待减卡顿：\(player.avPlayer.automaticallyWaitsToMinimizeStalling ? "开" : "关")")
            Text("当前集 RAM：\(activeCacheText)")
            if let latestAccess {
                Text(String(format: "观测码率：%.0f kb/s", latestAccess.observedBitrate / 1000))
                Text("卡顿次数：\(latestAccess.numberOfStalls)")
                Text("丢帧累计：\(latestAccess.numberOfDroppedVideoFrames)")
            } else {
                Text("网络统计：等待 AVPlayer 访问日志")
            }
            let streamLabel = player.currentStreamIsHLS == true
                ? "HLS（仅预解析地址）"
                : (player.currentStreamIsHLS == false ? "Range/MP4" : "解析中")
            let totalMiB = Double(max(0, player.prewarmedBytes)) / 1_048_576
            let retainedText = player.retainedEpisodes.isEmpty ? "无" : player.retainedEpisodes.map(String.init).joined(separator: ",")
            let upcomingText = player.prewarmEpisodes.isEmpty ? "无" : player.prewarmEpisodes.map(String.init).joined(separator: ",")
            Text("流类型：\(streamLabel)")
            Text(String(format: "RAM 缓存：%.1f MiB（上限 %d MiB）", totalMiB, player.effectiveRamBudgetMiB))
            Text("缓存窗口：已看[\(retainedText)] · 后续[\(upcomingText)]")
            Text("预热状态：\(player.prewarmStatus)")
            Text("等待原因：\(waitingReason)")
            Text("播放对象：\(player.isUsingCustomMP4Engine ? "AVSampleBufferDisplayLayer / BeixiaoguoPlaybackCore" : "AVPlayerLayer / AVPlayer")")
        }
        .font(.system(size: 10, weight: .medium, design: .monospaced))
        .foregroundColor(.white.opacity(0.94))
        .padding(10)
        .frame(maxWidth: 330, alignment: .leading)
        .background(Color.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.leading, horizontalInset)
        .padding(.top, topInset + (isLandscape ? 62 : 102))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    private func seekGesturePreview(target: Double, start: Double) -> some View {
        let delta = target - start
        return VStack(spacing: 9) {
            Group {
                if let image = seekThumbnail.image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                } else {
                    ZStack {
                        Color.white.opacity(0.08)
                        ProgressView().tint(.white.opacity(0.82))
                    }
                }
            }
            .frame(width: 232, height: 130)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(Color.white.opacity(0.12), lineWidth: 1)
            )

            HStack(spacing: 5) {
                Text(clock(target))
                    .font(.system(size: 15, weight: .bold, design: .monospaced))
                    .foregroundColor(.white)
                Text("/ \(clock(player.duration))")
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundColor(.white.opacity(0.74))
            }

            Capsule()
                .fill(Color.white.opacity(0.25))
                .frame(width: 180, height: 4)
                .overlay(alignment: .leading) {
                    GeometryReader { geometry in
                        Capsule()
                            .fill(accent)
                            .frame(
                                width: geometry.size.width * CGFloat(player.duration > 0 ? target / player.duration : 0),
                                height: 4
                            )
                    }
                }

            if abs(delta) >= 1 {
                Text("\(delta >= 0 ? "快进" : "后退") \(clock(abs(delta)))")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.white.opacity(0.62))
            }
        }
        .padding(13)
        .background(Color.black.opacity(0.76), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(Color.white.opacity(0.10), lineWidth: 1)
        )
    }

    private func requestSeekThumbnail(at seconds: Double) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastSeekThumbnailRequest >= 0.11 else { return }
        lastSeekThumbnailRequest = now
        guard let asset = player.avPlayer.currentItem?.asset else { return }
        seekThumbnail.request(asset: asset, seconds: seconds)
    }

    private func handleVideoGestureChanged(_ value: DragGesture.Value, size: CGSize) {
        if gestureStartPoint == nil {
            gestureStartPoint = value.startLocation
            gestureMode = controlsVisible ? .undecided : .revealOnly
            gestureStartBrightness = CGFloat(UIScreen.main.brightness)
            gestureWasPlaying = player.isPlaying
            scheduleDoubleSpeedHold()
            if gestureMode == .revealOnly {
                player.consumeAutoNextChromeSuppression()
                controlsVisible = true
                scheduleAutoHide()
                return
            }
            autoHideTask?.cancel()
        }

        let dx = value.translation.width
        let dy = value.translation.height
        let distance = hypot(dx, dy)

        if distance > 12, gestureMode != .holding {
            holdSpeedTask?.cancel()
            holdSpeedTask = nil
        }

        // Match Android: once movement crosses touch slop, this is a swipe,
        // even when the controls were hidden at touch-down.
        if gestureMode == .revealOnly && distance > 12 {
            gestureMode = .undecided
            autoHideTask?.cancel()
        }

        if gestureMode == .undecided && distance > 12, let start = gestureStartPoint {
            if abs(dy) > abs(dx) {
                gestureMode = .vertical
                player.beginVideoFrameCapture()
            } else if start.y < size.height / 2 {
                gestureMode = .brightness
            } else {
                gestureMode = .seeking
                seekGestureStart = player.position
                seekGestureTarget = player.position
                seekGestureWasPlaying = player.isPlaying
                if seekGestureWasPlaying { player.pausePlayback() }
            }
        }

        switch gestureMode {
        case .vertical:
            let atTopBoundary = dy > 0 && player.currentIndex == 0
            let atBottomBoundary = dy < 0 && player.currentIndex + 1 >= player.currentEpisodes.count
            swipeOffset = (atTopBoundary || atBottomBoundary) ? dy * 0.30 : dy
        case .brightness:
            let brightness = min(1, max(0, gestureStartBrightness + dx / max(1, size.width)))
            UIScreen.main.brightness = brightness
            statusMessage = "亮度 \(Int((brightness * 100).rounded()))%"
        case .seeking:
            let target = seekGestureStart + Double(dx / max(1, size.width)) * player.duration
            seekGestureTarget = min(player.duration, max(0, target))
            if let target = seekGestureTarget { requestSeekThumbnail(at: target) }
        case .holding:
            let holdDy = value.location.y - holdReferenceY
            let enterThreshold: CGFloat = 40
            let exitThreshold: CGFloat = 28
            let nextDirection: PlayerDoubleSpeedHoldDirection

            if holdStartedLocked {
                // Locked: enter down-to-exit at 40 pt; stay confirmed until pulled inside 28 pt.
                if holdSwipeDirection == .down {
                    nextDirection = holdDy >= exitThreshold ? .down : .none
                } else {
                    nextDirection = holdDy >= enterThreshold ? .down : .none
                }
            } else {
                // Unlocked: enter up-to-lock at -40 pt; stay confirmed until pulled inside -28 pt.
                if holdSwipeDirection == .up {
                    nextDirection = holdDy <= -exitThreshold ? .up : .none
                } else {
                    nextDirection = holdDy <= -enterThreshold ? .up : .none
                }
            }

            if nextDirection != holdSwipeDirection {
                let enteredConfirm = holdSwipeDirection == .none && nextDirection != .none
                holdSwipeDirection = nextDirection
                if enteredConfirm {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
            }
        case .idle, .undecided, .revealOnly:
            break
        }
    }

    private func handleVideoGestureEnded(_ value: DragGesture.Value, size: CGSize) {
        holdSpeedTask?.cancel()
        holdSpeedTask = nil
        let mode = gestureMode
        let dx = value.translation.width
        let dy = value.translation.height
        let predictedY = value.predictedEndTranslation.height

        switch mode {
        case .revealOnly:
            break
        case .undecided, .idle:
            if controlsVisible {
                player.togglePlayback()
                controlsVisible = true
            } else {
                controlsVisible = true
            }
            // Touch-down cancels the prior timer; restart it after every completed tap.
            scheduleAutoHide()
        case .vertical:
            let atFirstEpisode = player.currentIndex == 0
            let atLastEpisode = player.currentIndex + 1 >= player.currentEpisodes.count
            let hitTopBoundary = atFirstEpisode && (dy > 0 || predictedY > 0)
            let hitBottomBoundary = atLastEpisode && (dy < 0 || predictedY < 0)
            if hitTopBoundary || hitBottomBoundary {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    swipeOffset = 0
                }
                scheduleAutoHide()
                break
            }

            let distanceThreshold = max(size.height * 0.22, CGFloat(72))
            let flickThreshold = max(size.height * 0.35, CGFloat(140))
            let goNextFlick = dy < -20 && predictedY < -flickThreshold
            let goPreviousFlick = dy > 20 && predictedY > flickThreshold
            let goNext = dy < -distanceThreshold || goNextFlick
            let goPrevious = dy > distanceThreshold || goPreviousFlick
            let predictedVelocityDelta = abs(predictedY - dy)
            let quickFlick = predictedVelocityDelta >= max(size.height * 0.18, CGFloat(80))
            if goNext {
                moveEpisode(
                    next: true,
                    height: size.height,
                    predictedEndTranslation: predictedY,
                    quickFlick: quickFlick
                )
            } else if goPrevious {
                moveEpisode(
                    next: false,
                    height: size.height,
                    predictedEndTranslation: predictedY,
                    quickFlick: quickFlick
                )
            } else {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    swipeOffset = 0
                }
                scheduleAutoHide()
            }
        case .brightness:
            // Keep the brightness label transient; a persistent statusMessage blocks auto-hide.
            flashMessage("亮度 \(Int((UIScreen.main.brightness * 100).rounded()))%")
        case .seeking:
            let target = seekGestureTarget ?? seekGestureStart
            let resume = seekGestureWasPlaying
            seekGestureTarget = nil
            seekAndRestore(to: target, wasPlaying: resume)
            seekThumbnail.clearImage(after: 0.4)
            if !resume { scheduleAutoHide() }
        case .holding:
            player.endHold(direction: holdSwipeDirection)
            if player.isPlaying {
                controlsVisible = false
                autoHideTask?.cancel()
            } else {
                scheduleAutoHide()
            }
        }

        if mode == .vertical {
            // moveEpisode() captures the outgoing frame synchronously before returning.
            player.endVideoFrameCapture()
        }
        gestureStartPoint = nil
        gestureMode = .idle
        holdSwipeDirection = .none
        holdStartedLocked = false
        if mode != .vertical {
            swipeOffset = 0
        }
        _ = dx
    }

    private func episodePreviewSurface(
        cgImage: CGImage?,
        episodeNumber: Int,
        size: CGSize
    ) -> some View {
        ZStack {
            Color.black
            if let cgImage {
                Image(uiImage: UIImage(cgImage: cgImage))
                    .resizable()
                    .scaledToFit()
                    .frame(width: size.width, height: size.height)
            } else {
                if let coverURL = URL(string: player.currentSeriesCoverURL),
                   !player.currentSeriesCoverURL.isEmpty {
                    AsyncImage(url: coverURL) { phase in
                        if let image = phase.image {
                            image.resizable()
                                .scaledToFill()
                                .blur(radius: 16)
                                .overlay(Color.black.opacity(0.58))
                        } else {
                            Color.black
                        }
                    }
                    .frame(width: size.width, height: size.height)
                    .clipped()
                }

                VStack(spacing: 8) {
                    Text("第\(episodeNumber)集")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundColor(.white.opacity(0.92))
                    Text(player.currentTitle)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.white.opacity(0.64))
                        .lineLimit(1)
                }
                .padding(.horizontal, 20)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    private func cancelTransitionWaitTask() {
        transitionWaitToken &+= 1
        transitionWaitTask?.cancel()
        transitionWaitTask = nil
    }

    private func clearCommittedIncomingFrameIfReady() {
        guard waitingForCommittedFrame,
              let targetID = committedTargetEpisodeID,
              player.currentEpisode?.id == targetID,
              !player.isLoading else { return }

        guard player.firstFrameCommitted,
              player.presentationIdentityMatchesCurrentPlayback,
              player.videoPresentationAttached,
              player.videoPresentationBoundsValid,
              player.videoPresentationLayoutCommitted else { return }
        isVideoFrameReady = true
        waitingForCommittedFrame = false
        incomingTransitionFrame = nil
        incomingEpisodeNumber = nil
        committedTargetEpisodeID = nil
        cancelTransitionWaitTask()
    }

    private func moveEpisode(
        next: Bool,
        height: CGFloat,
        predictedEndTranslation: CGFloat,
        quickFlick: Bool
    ) {
        guard !isEpisodeTransitioning else { return }
        let sourceIndex = player.currentIndex
        let targetIndex = next ? sourceIndex + 1 : sourceIndex - 1
        guard player.currentEpisodes.indices.contains(targetIndex) else {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) { swipeOffset = 0 }
            scheduleAutoHide()
            return
        }

        let targetEpisode = player.currentEpisodes[targetIndex]
        cancelTransitionWaitTask()
        let waitToken = transitionWaitToken
        let sourcePlaybackSessionID = player.playbackSessionGeneration
        episodeTransitionGeneration += 1
        let transition = episodeTransitionGeneration
        let outgoingSnapshot = player.captureCurrentVideoFrame() ?? player.currentEpisodePreview
        let incomingPreview = next ? player.nextEpisodePreview : player.previousEpisodePreview
        player.retainEpisodePreview(outgoingSnapshot, at: sourceIndex)

        hideChromeAfterEpisodeChange = true
        autoHideTask?.cancel()

        var stageTransaction = Transaction()
        stageTransaction.disablesAnimations = true
        withTransaction(stageTransaction) {
            outgoingTransitionFrame = outgoingSnapshot
            incomingTransitionFrame = incomingPreview
            outgoingEpisodeNumber = player.currentEpisode?.number ?? targetEpisode.number
            incomingEpisodeNumber = targetEpisode.number
            committedTargetEpisodeID = targetEpisode.id
            waitingForCommittedFrame = true
            transitionDirection = next ? 1 : -1
            isEpisodeTransitioning = true
            isVideoFrameReady = false
        }

        // Start resolving/reusing the target item now, in parallel with its slide.
        player.playEpisode(at: targetIndex)

        let remainingRatio = max(
            CGFloat(0),
            min(CGFloat(1), (height - abs(swipeOffset)) / max(height, CGFloat(1)))
        )
        let slideDuration: Double
        if quickFlick {
            let heightValue = max(height, CGFloat(1))
            let flickFloor = max(CGFloat(0.35), CGFloat(140) / heightValue)
            let predictedRatio = min(CGFloat(1), abs(predictedEndTranslation) / heightValue)
            let flickIntensity = min(
                CGFloat(1),
                max(CGFloat(0), (predictedRatio - flickFloor) / max(CGFloat(0.01), 1 - flickFloor))
            )
            // A light flick finishes in 100–140 ms, with stronger projected
            // momentum moving toward the shorter end of the interval.
            slideDuration = 0.10 + Double(1 - flickIntensity) * 0.04
        } else {
            // A slower drag keeps a 160–220 ms completion window.
            slideDuration = 0.16 + Double(remainingRatio) * 0.06
        }

        withAnimation(.easeOut(duration: slideDuration)) {
            swipeOffset = next ? -height : height
        }

        transitionWaitTask = Task { @MainActor in
            defer {
                if transitionWaitToken == waitToken {
                    transitionWaitTask = nil
                }
            }

            do {
                try await Task.sleep(nanoseconds: UInt64(slideDuration * 1_000_000_000))
            } catch {
                return
            }
            guard !Task.isCancelled,
                  waitToken == transitionWaitToken,
                  transition == episodeTransitionGeneration else { return }

            var settleTransaction = Transaction()
            settleTransaction.disablesAnimations = true
            withTransaction(settleTransaction) {
                isEpisodeTransitioning = false
                transitionDirection = 0
                swipeOffset = 0
                outgoingTransitionFrame = nil
                outgoingEpisodeNumber = nil
            }

            controlsVisible = true
            if player.isPlaying {
                hideChromeAfterEpisodeChange = false
                scheduleAutoHide(after: 0.5)
            }

            // Wait for the exact target session's committed video presentation,
            // not merely for the episode resolver to finish. A disappeared view
            // or a superseding transition invalidates this task before it can
            // write diagnostics into the shared PlayerManager.
            let loadDeadline = Date().addingTimeInterval(18)
            var waitIdentity: DanmakuTransitionWaitIdentity?
            while Date() < loadDeadline {
                guard !Task.isCancelled,
                      waitToken == transitionWaitToken,
                      transition == episodeTransitionGeneration else { return }

                if player.errorMessage != nil {
                    waitingForCommittedFrame = false
                    incomingTransitionFrame = nil
                    incomingEpisodeNumber = nil
                    committedTargetEpisodeID = nil
                    cancelTransitionWaitTask()
                    return
                }

                if player.currentEpisode?.id == targetEpisode.id && !player.isLoading {
                    if waitIdentity == nil {
                        waitIdentity = DanmakuTransitionWaitIdentity(
                            token: waitToken,
                            sessionID: player.playbackSessionGeneration,
                            episodeID: targetEpisode.id,
                            danmakuGeneration: player.danmakuGeneration
                        )
                    }
                    guard let identity = waitIdentity,
                          identity.matches(
                            currentToken: transitionWaitToken,
                            currentSessionID: player.playbackSessionGeneration,
                            currentEpisodeID: player.currentEpisode?.id,
                            currentDanmakuGeneration: player.danmakuGeneration
                          ) else { return }

                    clearCommittedIncomingFrameIfReady()
                    if !waitingForCommittedFrame { return }
                }

                do {
                    try await Task.sleep(nanoseconds: 16_000_000)
                } catch {
                    return
                }
            }

            guard !Task.isCancelled,
                  waitToken == transitionWaitToken,
                  transition == episodeTransitionGeneration,
                  let identity = waitIdentity,
                  identity.matches(
                    currentToken: transitionWaitToken,
                    currentSessionID: player.playbackSessionGeneration,
                    currentEpisodeID: player.currentEpisode?.id,
                    currentDanmakuGeneration: player.danmakuGeneration
                  ),
                  waitingForCommittedFrame else { return }

            if player.firstFrameCommitted {
                player.reportDanmakuRenderDiagnostic(
                    "transition-wait-expired-first-frame-committed-layout-pending,token=\(waitToken)," +
                    "sessionID=\(identity.sessionID),episodeID=\(identity.episodeID)," +
                    "layoutCommitted=\(player.videoPresentationLayoutCommitted)"
                )
                return
            }

            guard identity.isPendingBeforeFirstFrame(
                currentToken: transitionWaitToken,
                currentSessionID: player.playbackSessionGeneration,
                currentEpisodeID: player.currentEpisode?.id,
                currentDanmakuGeneration: player.danmakuGeneration,
                waitingForCommittedFrame: waitingForCommittedFrame,
                firstFrameCommitted: player.firstFrameCommitted
            ) else { return }

            player.reportDanmakuRenderDiagnostic(
                "transition-timeout-no-fail-open,token=\(waitToken)," +
                "sourceSessionID=\(sourcePlaybackSessionID),sessionID=\(identity.sessionID)," +
                "episodeID=\(identity.episodeID),generation=\(identity.danmakuGeneration)," +
                "firstFrameCommitted=false,error=\(player.errorMessage ?? "none")"
            )
            // Deliberately do not evaluate or mutate Gate state here. Readiness
            // callbacks own the only path that can open the current transition.
        }
    }

    private func scheduleDoubleSpeedHold() {
        holdSpeedTask?.cancel()
        holdSpeedTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled,
                  isVideoTouchActive,
                  gestureStartPoint != nil,
                  (gestureMode == .undecided || gestureMode == .revealOnly),
                  !player.isLoading else { return }
            beginDoubleSpeedHold()
        }
    }

    private func beginDoubleSpeedHold() {
        guard (gestureMode == .undecided || gestureMode == .revealOnly), !player.isLoading else { return }
        holdStartedLocked = player.doubleSpeedState == .locked
        holdReferenceY = gestureStartPoint?.y ?? 0
        holdSwipeDirection = .none
        player.beginHold()
        guard player.doubleSpeedState == .held else {
            holdStartedLocked = false
            return
        }
        gestureMode = .holding
        controlsVisible = true
        autoHideTask?.cancel()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    private func cancelInterruptedVideoGesture() {
        guard gestureMode != .idle || gestureStartPoint != nil ||
              holdSpeedTask != nil || player.doubleSpeedState == .held else { return }
        holdSpeedTask?.cancel()
        holdSpeedTask = nil
        if player.doubleSpeedState == .held { player.endHold(direction: .none) }
        if gestureMode == .seeking {
            seekGestureTarget = nil
            seekThumbnail.clearImage(after: 0.4)
            if seekGestureWasPlaying && !player.playbackIsActivelyPlaying { player.resumePlayback() }
        }
        gestureStartPoint = nil
        gestureMode = .idle
        holdStartedLocked = false
        holdSwipeDirection = .none
        withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) { swipeOffset = 0 }
        scheduleAutoHide()
    }

    private func skip(by seconds: Double) {
        guard player.duration > 0 else { return }
        player.seek(to: min(player.duration, max(0, player.position + seconds)))
        revealControls()
    }

    private func seekAndRestore(to seconds: Double, wasPlaying: Bool) {
        Task { @MainActor in
            let completed = await player.seekAndWait(to: seconds)
            guard completed else { return }
            if wasPlaying {
                player.resumePlayback()
                scheduleAutoHideAfterSeekResume()
            }
        }
    }

    private func scheduleAutoHideAfterSeekResume() {
        seekAutoHideTask?.cancel()
        seekAutoHideTask = Task { @MainActor in
            var attempts = 0
            while !Task.isCancelled && !player.isPlaying && attempts < 10 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                attempts += 1
            }
            guard !Task.isCancelled else { return }
            seekAutoHideTask = nil
            scheduleAutoHide()
        }
    }

    private func chooseSleepTimer(_ choice: PlayerSleepChoice) {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepChoice = choice
        player.setStopAtEpisodeEnd(choice == .episodeEnd)

        switch choice {
        case .off:
            flashMessage("已关闭定时关闭")
        case .episodeEnd:
            flashMessage("将在本集结束时暂停")
        case .minutes(let minutes):
            flashMessage("\(minutes) 分钟后暂停")
            sleepTimerTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(minutes) * 60 * 1_000_000_000)
                guard !Task.isCancelled else { return }
                player.pausePlayback()
                sleepChoice = .off
                player.setStopAtEpisodeEnd(false)
                flashMessage("定时关闭，已暂停播放")
            }
        }
    }

    private func rotatePlayer(isLandscape: Bool) {
        guard !dualLocked else { return }
        PlayerOrientationPolicy.rotate(toLandscape: !isLandscape, rotationLocked: false)
        revealControls()
    }

    private func toggleDualLock(isLandscape: Bool) {
        dualLocked.toggle()
        PlayerOrientationPolicy.setRotationLocked(dualLocked, landscape: isLandscape)
        if dualLocked {
            flashMessage("已锁定触摸与屏幕方向")
            controlsVisible = true
            autoHideTask?.cancel()
        } else {
            flashMessage("已解除触摸与屏幕方向锁定")
            scheduleAutoHide()
        }
    }

    private func dismissPlayer() {
        autoHideTask?.cancel()
        sleepTimerTask?.cancel()
        pictureInPicture.stop()
        showMoreMenu = false
        showEpisodes = false
        showCast = false
        player.dismiss()
    }

    private func revealControls() {
        withAnimation(.easeInOut(duration: 0.18)) { controlsVisible = true }
        scheduleAutoHide()
    }

    private func scheduleAutoHide(after seconds: TimeInterval? = nil) {
        autoHideTask?.cancel()
        guard player.isPlaying, !dualLocked, !showCast, !showMoreMenu, !showEpisodes,
              statusMessage == nil, !isScrubbing, seekGestureTarget == nil else {
            controlsVisible = true
            return
        }
        // Preserve the half-second episode-transition deadline whichever observation fires first.
        let hideAfter = seconds ?? (hideChromeAfterEpisodeChange ? 0.5 : 3.0)
        controlsVisible = true
        autoHideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(max(0, hideAfter) * 1_000_000_000))
            guard !Task.isCancelled, player.isPlaying, !dualLocked, !showCast,
                  !showMoreMenu, !showEpisodes, statusMessage == nil,
                  !isScrubbing, seekGestureTarget == nil else { return }
            withAnimation(.easeInOut(duration: 0.24)) { controlsVisible = false }
            hideChromeAfterEpisodeChange = false
        }
    }

    private func flashMessage(_ message: String) {
        statusMessageTask?.cancel()
        withAnimation(.easeInOut(duration: 0.16)) {
            statusMessage = message
            controlsVisible = true
        }
        statusMessageTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            if statusMessage == message {
                withAnimation(.easeInOut(duration: 0.16)) { statusMessage = nil }
                statusMessageTask = nil
                scheduleAutoHide()
            }
        }
    }

    private func currentEpisodeRange(for episodeNumber: Int) -> Int {
        guard !player.currentEpisodes.isEmpty,
              let index = player.currentEpisodes.firstIndex(where: { $0.number == episodeNumber }) else { return 0 }
        return min(currentEpisodeRangeCount - 1, index / 50)
    }

    @MainActor
    private func checkForUpdates() async {
        isCheckingForUpdates = true
        defer { isCheckingForUpdates = false }

        guard let endpoint = URL(string: "https://api.github.com/repos/xiaobei206/beixiaoguo-ios-15.0/releases/latest") else {
            presentUpdateAlert(title: "无法检查更新", message: "更新地址无效。", available: false, url: nil)
            return
        }

        do {
            var request = URLRequest(url: endpoint)
            request.timeoutInterval = 15
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("Beixiaoguo-iOS", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw URLError(.badServerResponse)
            }

            let release = try JSONDecoder().decode(GitHubReleaseInfo.self, from: data)
            guard let releaseURL = URL(string: release.html_url), releaseURL.scheme == "https" else {
                throw URLError(.badURL)
            }

            let localVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
            let remoteVersion = release.tag_name.replacingOccurrences(of: "v", with: "")
            let newer = versionIsNewer(remoteVersion, than: localVersion)
            if newer {
                presentUpdateAlert(
                    title: "发现新版本 \(release.tag_name)",
                    message: "\(release.name ?? "贝小果 iOS 更新")\n当前版本：\(localVersion)\n最新版本：\(remoteVersion)",
                    available: true,
                    url: releaseURL
                )
            } else {
                presentUpdateAlert(
                    title: "已是最新版本",
                    message: "当前版本：\(localVersion)\nGitHub 最新稳定版：\(remoteVersion)",
                    available: false,
                    url: nil
                )
            }
        } catch {
            presentUpdateAlert(
                title: "检查更新失败",
                message: "无法获取 GitHub 最新版本：\(error.localizedDescription)",
                available: false,
                url: nil
            )
        }
    }

    private func presentUpdateAlert(title: String, message: String, available: Bool, url: URL?) {
        updateAlertTitle = title
        updateAlertMessage = message
        updateAvailable = available
        updateReleaseURL = url
        updateAlertPresented = true
        controlsVisible = true
    }

    private func versionIsNewer(_ remote: String, than local: String) -> Bool {
        let remoteParts = remote.split(separator: ".").map { Int($0) ?? 0 }
        let localParts = local.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(remoteParts.count, localParts.count) {
            let remoteValue = index < remoteParts.count ? remoteParts[index] : 0
            let localValue = index < localParts.count ? localParts[index] : 0
            if remoteValue != localValue { return remoteValue > localValue }
        }
        return false
    }

    private func playbackRateText(_ rate: Float) -> String {
        PlaybackSpeedFormatter.text(rate)
    }

    private func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let value = Int(seconds)
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}

private struct GitHubReleaseInfo: Decodable {
    let tag_name: String
    let html_url: String
    let name: String?
}

private final class SeekThumbnailProvider: ObservableObject {
    @Published private(set) var image: UIImage?
    private var generator: AVAssetImageGenerator?
    private var assetIdentity: ObjectIdentifier?
    private var requestGeneration = 0
    private var clearTask: Task<Void, Never>?

    func request(asset: AVAsset, seconds: Double) {
        guard seconds.isFinite, seconds >= 0 else { return }
        let identity = ObjectIdentifier(asset as AnyObject)
        if assetIdentity != identity {
            generator?.cancelAllCGImageGeneration()
            generator = AVAssetImageGenerator(asset: asset)
            generator?.appliesPreferredTrackTransform = true
            generator?.maximumSize = CGSize(width: 480, height: 320)
            generator?.requestedTimeToleranceBefore = CMTime(seconds: 0.2, preferredTimescale: 600)
            generator?.requestedTimeToleranceAfter = CMTime(seconds: 0.2, preferredTimescale: 600)
            assetIdentity = identity
            image = nil
        }
        guard let generator else { return }
        clearTask?.cancel()
        generator.cancelAllCGImageGeneration()
        requestGeneration += 1
        let generation = requestGeneration
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        generator.generateCGImagesAsynchronously(forTimes: [NSValue(time: time)]) { [weak self] _, cgImage, _, result, _ in
            guard result == .succeeded, let cgImage else { return }
            let frame = UIImage(cgImage: cgImage)
            DispatchQueue.main.async {
                guard let self, self.requestGeneration == generation else { return }
                self.image = frame
            }
        }
    }

    func clearImage(after seconds: TimeInterval) {
        clearTask?.cancel()
        let generation = requestGeneration
        clearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
            guard !Task.isCancelled, let self, self.requestGeneration == generation else { return }
            self.image = nil
        }
    }

    func cancel() {
        requestGeneration += 1
        clearTask?.cancel()
        generator?.cancelAllCGImageGeneration()
        generator = nil
        assetIdentity = nil
        image = nil
    }
}

private struct TVHandoffGlyph: View {
    var body: some View {
        GeometryReader { geometry in
            let scale = min(geometry.size.width, geometry.size.height) / 24
            Path { path in
                // Material Icons.Filled.Cast silhouette.
                path.move(to: CGPoint(x: 1, y: 18))
                path.addLine(to: CGPoint(x: 1, y: 21))
                path.addLine(to: CGPoint(x: 4, y: 21))
                path.addCurve(to: CGPoint(x: 1, y: 18), control1: CGPoint(x: 2.66, y: 18), control2: CGPoint(x: 1, y: 19.34))
                path.move(to: CGPoint(x: 1, y: 14))
                path.addLine(to: CGPoint(x: 1, y: 17))
                path.addCurve(to: CGPoint(x: 6, y: 22), control1: CGPoint(x: 3.76, y: 17), control2: CGPoint(x: 6, y: 19.24))
                path.addLine(to: CGPoint(x: 9, y: 22))
                path.addCurve(to: CGPoint(x: 1, y: 14), control1: CGPoint(x: 9, y: 17.58), control2: CGPoint(x: 5.42, y: 14))
                path.move(to: CGPoint(x: 1, y: 10))
                path.addLine(to: CGPoint(x: 1, y: 13))
                path.addCurve(to: CGPoint(x: 10, y: 22), control1: CGPoint(x: 5.97, y: 13), control2: CGPoint(x: 10, y: 17.03))
                path.addLine(to: CGPoint(x: 13, y: 22))
                path.addCurve(to: CGPoint(x: 1, y: 10), control1: CGPoint(x: 13, y: 15.37), control2: CGPoint(x: 7.63, y: 10))
                path.move(to: CGPoint(x: 21, y: 3))
                path.addLine(to: CGPoint(x: 3, y: 3))
                path.addCurve(to: CGPoint(x: 1, y: 5), control1: CGPoint(x: 1.9, y: 3), control2: CGPoint(x: 1, y: 3.9))
                path.addLine(to: CGPoint(x: 1, y: 8))
                path.addLine(to: CGPoint(x: 3, y: 8))
                path.addLine(to: CGPoint(x: 3, y: 5))
                path.addLine(to: CGPoint(x: 21, y: 5))
                path.addLine(to: CGPoint(x: 21, y: 19))
                path.addLine(to: CGPoint(x: 14, y: 19))
                path.addLine(to: CGPoint(x: 14, y: 22))
                path.addLine(to: CGPoint(x: 21, y: 22))
                path.addCurve(to: CGPoint(x: 23, y: 20), control1: CGPoint(x: 22.1, y: 22), control2: CGPoint(x: 23, y: 21.1))
                path.addLine(to: CGPoint(x: 23, y: 5))
                path.addCurve(to: CGPoint(x: 21, y: 3), control1: CGPoint(x: 23, y: 3.9), control2: CGPoint(x: 22.1, y: 3))
                path.closeSubpath()
            }
            .applying(CGAffineTransform(scaleX: scale, y: scale))
            .fill(Color.white)
            .frame(width: 24 * scale, height: 24 * scale)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct AirPlayRouteButton: UIViewRepresentable {
    let onWillPresentRoutes: () -> Void

    final class Coordinator: NSObject, AVRoutePickerViewDelegate {
        var onWillPresentRoutes: () -> Void

        init(onWillPresentRoutes: @escaping () -> Void) {
            self.onWillPresentRoutes = onWillPresentRoutes
        }

        func routePickerViewWillBeginPresentingRoutes(_ routePickerView: AVRoutePickerView) {
            onWillPresentRoutes()
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onWillPresentRoutes: onWillPresentRoutes)
    }

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView(frame: .zero)
        picker.delegate = context.coordinator
        picker.tintColor = .white
        picker.activeTintColor = .white
        picker.backgroundColor = .clear
        picker.prioritizesVideoDevices = true
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        context.coordinator.onWillPresentRoutes = onWillPresentRoutes
        uiView.delegate = context.coordinator
        uiView.tintColor = .white
        uiView.activeTintColor = .white
    }
}

private struct ClockBatteryPill: View {
    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
    @State private var now = Date()
    @State private var batteryLevel = UIDevice.current.batteryLevel
    @State private var batteryState = UIDevice.current.batteryState
    private let ticker = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 6) {
            Text(timeText)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundColor(.white)

            Image(systemName: batterySymbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(batteryTint)

            Text(batteryText)
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundColor(.white)

            if batteryState == .charging || batteryState == .full {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(.white)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(Color.black.opacity(0.60), in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.08), lineWidth: 1))
        .onAppear {
            UIDevice.current.isBatteryMonitoringEnabled = true
            refreshBattery()
        }
        .onDisappear {
            UIDevice.current.isBatteryMonitoringEnabled = false
        }
        .onReceive(ticker) { date in
            now = date
            refreshBattery()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("当前时间 \(timeText)，电量 \(batteryText)")
    }

    private var timeText: String {
        Self.timeFormatter.string(from: now)
    }

    private var batteryText: String {
        guard batteryLevel >= 0 else { return "—" }
        return "\(Int((batteryLevel * 100).rounded()))%"
    }

    private var batterySymbol: String {
        guard batteryLevel >= 0 else { return "battery.100" }
        if batteryLevel >= 0.875 { return "battery.100" }
        if batteryLevel >= 0.625 { return "battery.75" }
        if batteryLevel >= 0.375 { return "battery.50" }
        if batteryLevel >= 0.125 { return "battery.25" }
        return "battery.0"
    }

    private var batteryTint: Color {
        guard batteryLevel >= 0 else { return .white }
        let percent = Int((batteryLevel * 100).rounded())
        if percent <= 20 { return Color(red: 0.96, green: 0.22, blue: 0.20) }
        if percent < 50 { return Color(red: 1.0, green: 0.77, blue: 0.08) }
        return .white
    }

    private func refreshBattery() {
        batteryLevel = UIDevice.current.batteryLevel
        batteryState = UIDevice.current.batteryState
    }
}

private final class PictureInPictureManager: NSObject, ObservableObject, AVPictureInPictureControllerDelegate {
    @Published private(set) var isActive = false
    @Published private(set) var failureMessage: String?
    var onActiveStateChanged: ((Bool) -> Void)?
    private weak var attachedLayer: AVPlayerLayer?
    private var controller: AVPictureInPictureController?

    var isSupported: Bool {
        AVPictureInPictureController.isPictureInPictureSupported()
    }

    func attach(to layer: AVPlayerLayer) {
        guard isSupported else { return }
        if attachedLayer === layer, controller != nil { return }
        controller?.delegate = nil
        attachedLayer = layer
        guard let made = AVPictureInPictureController(playerLayer: layer) else { return }
        made.delegate = self
        made.canStartPictureInPictureAutomaticallyFromInline = true
        controller = made
    }

    func start(onUnavailable: () -> Void) {
        guard isSupported, let controller, controller.isPictureInPicturePossible else {
            onUnavailable()
            return
        }
        controller.startPictureInPicture()
    }

    func stop() {
        if controller?.isPictureInPictureActive == true {
            controller?.stopPictureInPicture()
        }
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        isActive = true
        onActiveStateChanged?(true)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        isActive = false
        onActiveStateChanged?(false)
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        isActive = false
        onActiveStateChanged?(false)
        failureMessage = "无法启动画中画：\(error.localizedDescription)"
    }

    deinit {
        controller?.delegate = nil
    }
}

private final class PlayerSampleBufferDisplayLinkProxy: NSObject {
    weak var target: PlayerLayerView?

    @objc func tick(_ link: CADisplayLink) {
        target?.displayRefreshTick(link)
    }
}

private final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    var onReadyForDisplay: ((Bool) -> Void)?
    var onVideoRectChange: ((CGRect) -> Void)?
    var onDisplayTick: ((Int32) -> Bool)?
    var onDisplayFailure: ((String) -> Void)?
    var onPresentationStateChange: ((Bool, CGRect, Bool) -> Void)?
    private var usesAVPlayer = true
    private var isLoading = false
    private var didReportAVPlayerReadyForDisplay = false

    private var readyObservation: NSKeyValueObservation?
    private weak var attachedSampleBufferLayer: AVSampleBufferDisplayLayer?
    private weak var attachedStandbySampleBufferLayer: AVSampleBufferDisplayLayer?
    private var didReportSampleBufferReady = false
    private var didReportDisplayFailure = false
    private var sampleBufferPresentationSize: CGSize?
    private var displayLink: CADisplayLink?
    private var displayLinkProxy: PlayerSampleBufferDisplayLinkProxy?
    private var lastReportedVideoRect = CGRect.null
    private var presentationSessionID = -1
    private var presentationGeneration = -1
    private var presentationEpisodeID = ""
    private var presentationEngineID = ""
    private var hasEnqueuedFirstFrameProvider: () -> Bool = { false }
    private var layoutRevision = 0
    private var layoutTransactionCommitted = false
    private var lastReportedAttached: Bool?
    private var lastReportedBoundsValid: Bool?
    private var lastReportedLayoutCommitted: Bool?

    func reportVideoRect() {
        let rect: CGRect
        if attachedSampleBufferLayer != nil,
           let presentationSize = sampleBufferPresentationSize,
           presentationSize.width.isFinite,
           presentationSize.height.isFinite,
           presentationSize.width > 0,
           presentationSize.height > 0,
           bounds.width > 1,
           bounds.height > 1 {
            let videoAspect = presentationSize.width / presentationSize.height
            let boundsAspect = bounds.width / bounds.height
            if boundsAspect > videoAspect {
                let width = bounds.height * videoAspect
                rect = CGRect(
                    x: bounds.midX - width / 2,
                    y: bounds.minY,
                    width: width,
                    height: bounds.height
                )
            } else {
                let height = bounds.width / videoAspect
                rect = CGRect(
                    x: bounds.minX,
                    y: bounds.midY - height / 2,
                    width: bounds.width,
                    height: height
                )
            }
        } else {
            rect = playerLayer.videoRect
        }
        let rectIsValid = rect.width > 1 && rect.height > 1
        let previousRectWasValid = lastReportedVideoRect.width > 1 && lastReportedVideoRect.height > 1
        guard lastReportedVideoRect.isNull ||
              (rectIsValid != previousRectWasValid) ||
              abs(lastReportedVideoRect.minX - rect.minX) > 1 ||
              abs(lastReportedVideoRect.minY - rect.minY) > 1 ||
              abs(lastReportedVideoRect.width - rect.width) > 1 ||
              abs(lastReportedVideoRect.height - rect.height) > 1 else { return }
        lastReportedVideoRect = rect
        emitVideoRectChange(rect)
    }

    private func matchesPresentationIdentity(
        sessionID: Int,
        presentationGeneration: Int,
        episodeID: String,
        engineID: String
    ) -> Bool {
        presentationSessionID == sessionID &&
        self.presentationGeneration == presentationGeneration &&
        presentationEpisodeID == episodeID &&
        presentationEngineID == engineID
    }

    private func emitVideoRectChange(_ rect: CGRect) {
        let sessionID = presentationSessionID
        let presentationGeneration = self.presentationGeneration
        let episodeID = presentationEpisodeID
        let engineID = presentationEngineID
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  self.matchesPresentationIdentity(
                    sessionID: sessionID,
                    presentationGeneration: presentationGeneration,
                    episodeID: episodeID,
                    engineID: engineID
                  ) else { return }
            self.onVideoRectChange?(rect)
        }
    }

    private func emitPresentationStateChange(
        attached: Bool,
        bounds: CGRect,
        layoutCommitted: Bool
    ) {
        let sessionID = presentationSessionID
        let presentationGeneration = self.presentationGeneration
        let episodeID = presentationEpisodeID
        let engineID = presentationEngineID
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  self.matchesPresentationIdentity(
                    sessionID: sessionID,
                    presentationGeneration: presentationGeneration,
                    episodeID: episodeID,
                    engineID: engineID
                  ) else { return }
            self.onPresentationStateChange?(attached, bounds, layoutCommitted)
        }
    }

    private func emitReadyForDisplay(_ ready: Bool) {
        let sessionID = presentationSessionID
        let presentationGeneration = self.presentationGeneration
        let episodeID = presentationEpisodeID
        let engineID = presentationEngineID
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  self.matchesPresentationIdentity(
                    sessionID: sessionID,
                    presentationGeneration: presentationGeneration,
                    episodeID: episodeID,
                    engineID: engineID
                  ) else { return }
            self.onReadyForDisplay?(ready)
        }
    }


    func configureSampleBufferLayer(
        _ sampleBufferLayer: AVSampleBufferDisplayLayer?,
        presentationSize: CGSize?,
        sessionID: Int,
        presentationGeneration: Int,
        episodeID: String,
        engineID: String,
        usesAVPlayer: Bool,
        isLoading: Bool,
        hasEnqueuedFirstFrame: @escaping () -> Bool,
        onPresentationStateChange: @escaping (Bool, CGRect, Bool) -> Void,
        onDisplayTick: @escaping (Int32) -> Bool,
        onDisplayFailure: @escaping (String) -> Void
    ) {
        self.onDisplayTick = onDisplayTick
        self.onDisplayFailure = onDisplayFailure
        self.onPresentationStateChange = onPresentationStateChange
        self.usesAVPlayer = usesAVPlayer
        self.isLoading = isLoading
        self.hasEnqueuedFirstFrameProvider = hasEnqueuedFirstFrame
        sampleBufferPresentationSize = presentationSize

        let identityChanged = presentationSessionID != sessionID ||
            self.presentationGeneration != presentationGeneration ||
            presentationEpisodeID != episodeID || presentationEngineID != engineID
        if identityChanged {
            presentationSessionID = sessionID
            self.presentationGeneration = presentationGeneration
            presentationEpisodeID = episodeID
            presentationEngineID = engineID
            lastReportedVideoRect = .null
            didReportSampleBufferReady = false
            didReportDisplayFailure = false
            layoutTransactionCommitted = false
            lastReportedAttached = nil
            lastReportedBoundsValid = nil
            lastReportedLayoutCommitted = nil
            didReportAVPlayerReadyForDisplay = false
        }

        if attachedSampleBufferLayer !== sampleBufferLayer {
            didReportSampleBufferReady = false
            didReportDisplayFailure = false
            let oldLayer = attachedSampleBufferLayer
            let promotedFromStandby = sampleBufferLayer != nil &&
                sampleBufferLayer === attachedStandbySampleBufferLayer &&
                sampleBufferLayer?.superlayer === layer
            attachedSampleBufferLayer = sampleBufferLayer
            if promotedFromStandby, let sampleBufferLayer {
                attachedStandbySampleBufferLayer = nil
                sampleBufferLayer.videoGravity = .resizeAspect
                oldLayer?.removeFromSuperlayer()
                layoutTransactionCommitted = sampleBufferLayer.frame == bounds &&
                    bounds.width > 1 && bounds.height > 1
                startDisplayLink()
            } else {
                layoutTransactionCommitted = false
                oldLayer?.removeFromSuperlayer()
                if let sampleBufferLayer {
                    sampleBufferLayer.videoGravity = .resizeAspect
                    if sampleBufferLayer.superlayer !== layer {
                        layer.addSublayer(sampleBufferLayer)
                    }
                    startDisplayLink()
                } else {
                    stopDisplayLink()
                }
            }
        }
        updateAttachedSampleBufferLayerFrameIfNeeded()
        updateStandbySampleBufferLayerFrameIfNeeded()
        reportPresentationStateIfChanged(force: identityChanged)
        reportVideoRect()
        evaluateSampleBufferFirstFrameCommit()

        // AVPlayerLayer can remain ready across replaceCurrentItem(with: item),
        // without producing a fresh KVO .new event. Recheck once the new episode
        // is no longer loading and its current item is ready.
        if usesAVPlayer,
           attachedSampleBufferLayer == nil,
           !isLoading,
           !didReportAVPlayerReadyForDisplay,
           playerLayer.isReadyForDisplay,
           playerLayer.player?.currentItem?.status == .readyToPlay {
            didReportAVPlayerReadyForDisplay = true
            emitReadyForDisplay(true)
            reportVideoRect()
        }
    }

    func configureStandbySampleBufferLayer(_ standbyLayer: AVSampleBufferDisplayLayer?) {
        if attachedStandbySampleBufferLayer !== standbyLayer {
            if let oldLayer = attachedStandbySampleBufferLayer,
               oldLayer !== attachedSampleBufferLayer {
                oldLayer.removeFromSuperlayer()
            }
            attachedStandbySampleBufferLayer = standbyLayer
        }
        guard let standbyLayer, standbyLayer !== attachedSampleBufferLayer else { return }
        standbyLayer.videoGravity = .resizeAspect
        if standbyLayer.superlayer !== layer || layer.sublayers?.first !== standbyLayer {
            layer.insertSublayer(standbyLayer, at: 0)
        }
        updateStandbySampleBufferLayerFrameIfNeeded()
    }

    private func updateStandbySampleBufferLayerFrameIfNeeded() {
        guard let standbyLayer = attachedStandbySampleBufferLayer,
              standbyLayer !== attachedSampleBufferLayer,
              standbyLayer.frame != bounds else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        standbyLayer.frame = bounds
        CATransaction.commit()
    }

    private func updateAttachedSampleBufferLayerFrameIfNeeded() {
        guard let sampleBufferLayer = attachedSampleBufferLayer else { return }
        guard sampleBufferLayer.frame != bounds || !layoutTransactionCommitted else { return }

        layoutRevision += 1
        let revision = layoutRevision
        layoutTransactionCommitted = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sampleBufferLayer.frame = bounds
        CATransaction.setCompletionBlock { [weak self, weak sampleBufferLayer] in
            DispatchQueue.main.async {
                guard let self,
                      let sampleBufferLayer,
                      self.attachedSampleBufferLayer === sampleBufferLayer,
                      self.layoutRevision == revision else { return }
                self.layoutTransactionCommitted = true
                self.reportPresentationStateIfChanged()
                self.evaluateSampleBufferFirstFrameCommit()
            }
        }
        CATransaction.commit()
    }

    private func reportPresentationStateIfChanged(force: Bool = false) {
        let attached = window != nil
        let boundsValid = bounds.width.isFinite && bounds.height.isFinite &&
            bounds.width > 1 && bounds.height > 1
        let layoutCommitted = attachedSampleBufferLayer == nil ? true : layoutTransactionCommitted
        guard force ||
              lastReportedAttached != attached ||
              lastReportedBoundsValid != (attached && boundsValid) ||
              lastReportedLayoutCommitted != layoutCommitted else { return }
        lastReportedAttached = attached
        lastReportedBoundsValid = attached && boundsValid
        lastReportedLayoutCommitted = layoutCommitted
        emitPresentationStateChange(
            attached: attached,
            bounds: bounds,
            layoutCommitted: layoutCommitted
        )
    }

    private func evaluateSampleBufferFirstFrameCommit() {
        guard let sampleBufferLayer = attachedSampleBufferLayer else { return }
        let boundsValid = bounds.width.isFinite && bounds.height.isFinite &&
            bounds.width > 1 && bounds.height > 1 &&
            sampleBufferLayer.frame.width > 1 && sampleBufferLayer.frame.height > 1
        let readiness = PlaybackFirstFrameCommitReadiness(
            sampleEnqueued: hasEnqueuedFirstFrameProvider(),
            displayLayerRendering: sampleBufferLayer.status == .rendering,
            displayLayerHasError: sampleBufferLayer.error != nil,
            viewAttached: window != nil,
            boundsValid: boundsValid,
            layoutTransactionCommitted: layoutTransactionCommitted
        )
        guard readiness.isCommitted, !didReportSampleBufferReady else { return }
        didReportSampleBufferReady = true
        // This marks a committed presentation pipeline, not physical display scan-out.
        emitReadyForDisplay(true)
    }

    func displayRefreshTick(_ link: CADisplayLink) {
        guard let sampleBufferLayer = attachedSampleBufferLayer else { return }
        if sampleBufferLayer.status == .failed {
            guard !didReportDisplayFailure else { return }
            didReportDisplayFailure = true
            onDisplayFailure?(
                "AVSampleBufferDisplayLayer failed: " +
                (sampleBufferLayer.error?.localizedDescription ?? "unknown renderer error")
            )
            return
        }
        // CADisplayLink is an auxiliary re-evaluation event, not a presented-frame callback.
        // Derive the cadence from the actual delivered display-link interval instead
        // of assuming the display's maximum supported refresh rate is active.
        let callbackInterval = link.targetTimestamp - link.timestamp
        let fallbackMaximum = window?.screen.maximumFramesPerSecond ?? UIScreen.main.maximumFramesPerSecond
        let measuredRefreshRate = callbackInterval.isFinite && callbackInterval > 0
            ? Int32(min(240, max(1, Int((1.0 / callbackInterval).rounded()))))
            : Int32(min(240, max(1, fallbackMaximum)))
        _ = onDisplayTick?(measuredRefreshRate)
        evaluateSampleBufferFirstFrameCommit()
    }

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        let proxy = PlayerSampleBufferDisplayLinkProxy()
        proxy.target = self
        let link = CADisplayLink(target: proxy, selector: #selector(PlayerSampleBufferDisplayLinkProxy.tick(_:)))
        link.add(to: .main, forMode: .common)
        displayLinkProxy = proxy
        displayLink = link
    }

    func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        displayLinkProxy = nil
    }

    func observeReadyForDisplay() {
        readyObservation?.invalidate()
        readyObservation = playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] layer, _ in
            let ready = layer.isReadyForDisplay
            let observedSessionID = self?.presentationSessionID ?? -1
            let observedPresentationGeneration = self?.presentationGeneration ?? -1
            let observedEpisodeID = self?.presentationEpisodeID ?? ""
            let observedEngineID = self?.presentationEngineID ?? ""
            DispatchQueue.main.async {
                guard let self,
                      self.usesAVPlayer,
                      self.attachedSampleBufferLayer == nil,
                      (!ready || !self.isLoading),
                      self.matchesPresentationIdentity(
                          sessionID: observedSessionID,
                          presentationGeneration: observedPresentationGeneration,
                          episodeID: observedEpisodeID,
                          engineID: observedEngineID
                      ) else { return }
                self.didReportAVPlayerReadyForDisplay = ready
                self.emitReadyForDisplay(ready)
                self.reportVideoRect()
            }
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            layoutTransactionCommitted = false
        } else {
            updateAttachedSampleBufferLayerFrameIfNeeded()
        }
        reportPresentationStateIfChanged()
        evaluateSampleBufferFirstFrameCommit()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateAttachedSampleBufferLayerFrameIfNeeded()
        updateStandbySampleBufferLayerFrameIfNeeded()
        reportPresentationStateIfChanged()
        reportVideoRect()
        evaluateSampleBufferFirstFrameCommit()
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        playerLayer.videoGravity = .resizeAspect
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        backgroundColor = .black
        playerLayer.videoGravity = .resizeAspect
    }

    deinit {
        readyObservation?.invalidate()
        displayLink?.invalidate()
        attachedSampleBufferLayer?.removeFromSuperlayer()
        if attachedStandbySampleBufferLayer !== attachedSampleBufferLayer {
            attachedStandbySampleBufferLayer?.removeFromSuperlayer()
        }
    }
}

private struct PlayerLayerSurface: UIViewRepresentable {
    let player: AVPlayer
    let pictureInPicture: PictureInPictureManager
    let sampleBufferDisplayLayer: AVSampleBufferDisplayLayer?
    let standbySampleBufferDisplayLayer: AVSampleBufferDisplayLayer?
    let sampleBufferPresentationSize: CGSize?
    let sessionID: Int
    let presentationGeneration: Int
    let episodeID: String
    let engineID: String
    let usesAVPlayer: Bool
    let isLoading: Bool
    let hasEnqueuedFirstFrame: () -> Bool
    let onPresentationStateChange: (Bool, CGRect, Bool) -> Void
    let onDisplayTick: (Int32) -> Bool
    let onDisplayFailure: (String) -> Void
    let onReadyForDisplay: (Bool) -> Void
    let onVideoRectChange: (CGRect) -> Void

    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.onReadyForDisplay = onReadyForDisplay
        view.onVideoRectChange = onVideoRectChange
        view.onDisplayTick = onDisplayTick
        view.onDisplayFailure = onDisplayFailure
        view.playerLayer.player = usesAVPlayer ? player : nil
        view.configureSampleBufferLayer(
            sampleBufferDisplayLayer,
            presentationSize: sampleBufferPresentationSize,
            sessionID: sessionID,
            presentationGeneration: presentationGeneration,
            episodeID: episodeID,
            engineID: engineID,
            usesAVPlayer: usesAVPlayer,
            isLoading: isLoading,
            hasEnqueuedFirstFrame: hasEnqueuedFirstFrame,
            onPresentationStateChange: onPresentationStateChange,
            onDisplayTick: onDisplayTick,
            onDisplayFailure: onDisplayFailure
        )
        view.configureStandbySampleBufferLayer(standbySampleBufferDisplayLayer)
        view.observeReadyForDisplay()
        pictureInPicture.attach(to: view.playerLayer)
        return view
    }

    func updateUIView(_ uiView: PlayerLayerView, context: Context) {
        uiView.onReadyForDisplay = onReadyForDisplay
        uiView.onVideoRectChange = onVideoRectChange
        uiView.onDisplayTick = onDisplayTick
        uiView.onDisplayFailure = onDisplayFailure
        let desiredPlayer: AVPlayer? = usesAVPlayer ? player : nil
        if uiView.playerLayer.player !== desiredPlayer {
            uiView.playerLayer.player = desiredPlayer
        }
        uiView.playerLayer.videoGravity = .resizeAspect
        uiView.configureSampleBufferLayer(
            sampleBufferDisplayLayer,
            presentationSize: sampleBufferPresentationSize,
            sessionID: sessionID,
            presentationGeneration: presentationGeneration,
            episodeID: episodeID,
            engineID: engineID,
            usesAVPlayer: usesAVPlayer,
            isLoading: isLoading,
            hasEnqueuedFirstFrame: hasEnqueuedFirstFrame,
            onPresentationStateChange: onPresentationStateChange,
            onDisplayTick: onDisplayTick,
            onDisplayFailure: onDisplayFailure
        )
        uiView.configureStandbySampleBufferLayer(standbySampleBufferDisplayLayer)
        pictureInPicture.attach(to: uiView.playerLayer)
    }

    static func dismantleUIView(_ uiView: PlayerLayerView, coordinator: ()) {
        uiView.stopDisplayLink()
        uiView.configureSampleBufferLayer(
            nil,
            presentationSize: nil,
            sessionID: -1,
            presentationGeneration: -1,
            episodeID: "",
            engineID: "",
            usesAVPlayer: false,
            isLoading: true,
            hasEnqueuedFirstFrame: { false },
            onPresentationStateChange: { _, _, _ in },
            onDisplayTick: { _ in false },
            onDisplayFailure: { _ in }
        )
        uiView.configureStandbySampleBufferLayer(nil)
    }
}

private struct DanmakuRenderItem {
    let text: String
    let offsetMs: Double
}

private struct DanmakuOverlay: UIViewRepresentable {
    let player: PlayerManager
    let clockIdentity: ObjectIdentifier
    let engineID: String
    let sessionID: Int
    let episodeID: String
    let generation: Int
    let revision: Int
    let showDanmaku: Bool

    final class Coordinator {
        weak var player: PlayerManager?
        private var clockIdentity: ObjectIdentifier?
        private var engineID = ""
        private var sessionID = Int.min
        private var episodeID = ""
        private var generation = Int.min
        private var revision = Int.min
        private var enabled: Bool?

        func record(
            player: PlayerManager,
            clockIdentity: ObjectIdentifier,
            engineID: String,
            sessionID: Int,
            episodeID: String,
            generation: Int,
            revision: Int,
            enabled: Bool
        ) {
            self.player = player
            self.clockIdentity = clockIdentity
            self.engineID = engineID
            self.sessionID = sessionID
            self.episodeID = episodeID
            self.generation = generation
            self.revision = revision
            self.enabled = enabled
        }

        func needsRefresh(
            clockIdentity nextClockIdentity: ObjectIdentifier,
            engineID nextEngineID: String,
            sessionID nextSessionID: Int,
            episodeID nextEpisodeID: String,
            generation nextGeneration: Int,
            revision nextRevision: Int,
            enabled nextEnabled: Bool
        ) -> Bool {
            guard clockIdentity != nextClockIdentity ||
                  engineID != nextEngineID ||
                  sessionID != nextSessionID ||
                  episodeID != nextEpisodeID ||
                  generation != nextGeneration ||
                  revision != nextRevision ||
                  enabled != nextEnabled else { return false }
            clockIdentity = nextClockIdentity
            engineID = nextEngineID
            sessionID = nextSessionID
            episodeID = nextEpisodeID
            generation = nextGeneration
            revision = nextRevision
            enabled = nextEnabled
            return true
        }

        var lifecycleIdentity: (ObjectIdentifier?, String, Int, String, Int, Int, Bool) {
            (clockIdentity, engineID, sessionID, episodeID, generation, revision, enabled ?? false)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    private static func identityIsCurrent(
        player: PlayerManager,
        clockIdentity: ObjectIdentifier,
        engineID: String,
        sessionID: Int,
        episodeID: String,
        generation: Int
    ) -> Bool {
        player.playbackSessionGeneration == sessionID &&
        player.currentEpisode?.id == episodeID &&
        player.activePlaybackEngineID == engineID &&
        player.danmakuGeneration == generation &&
        ObjectIdentifier(player.playbackMediaClock) == clockIdentity
    }

    private func installCallbacks(on view: DanmakuDrawingView) {
        let expectedClockIdentity = clockIdentity
        let expectedEngineID = engineID
        let expectedSessionID = sessionID
        let expectedEpisodeID = episodeID
        let expectedGeneration = generation

        view.onDiagnostic = { [weak player] report in
            DispatchQueue.main.async {
                guard let player,
                      Self.identityIsCurrent(
                        player: player,
                        clockIdentity: expectedClockIdentity,
                        engineID: expectedEngineID,
                        sessionID: expectedSessionID,
                        episodeID: expectedEpisodeID,
                        generation: expectedGeneration
                      ) else { return }
                if report.hasPrefix("DANMAKU_RENDER_EMIT ") || report.hasPrefix("DANMAKU_RENDER_TICK ") {
                    player.reportDanmakuRenderEvent(report)
                } else {
                    player.reportDanmakuRenderDiagnostic(report)
                }
            }
        }
        view.onClockUnbind = { [weak player] clock, callbackSessionID, callbackEpisodeID, callbackGeneration, rendererID, reason in
            DispatchQueue.main.async {
                guard let player,
                      callbackSessionID == expectedSessionID,
                      callbackEpisodeID == expectedEpisodeID,
                      callbackGeneration == expectedGeneration,
                      ObjectIdentifier(clock) == expectedClockIdentity,
                      Self.identityIsCurrent(
                        player: player,
                        clockIdentity: expectedClockIdentity,
                        engineID: expectedEngineID,
                        sessionID: expectedSessionID,
                        episodeID: expectedEpisodeID,
                        generation: expectedGeneration
                      ) else { return }
                player.reportDanmakuClockUnbinding(
                    clock: clock,
                    sessionID: callbackSessionID,
                    episodeID: callbackEpisodeID,
                    engineID: expectedEngineID,
                    generation: callbackGeneration,
                    rendererID: rendererID,
                    unbindReason: reason
                )
            }
        }
    }

    private func reportClockBindingAsync(clock: PlaybackMediaClock, rendererID: String, reason: String) {
        let expectedClockIdentity = clockIdentity
        let expectedEngineID = engineID
        let expectedSessionID = sessionID
        let expectedEpisodeID = episodeID
        let expectedGeneration = generation
        DispatchQueue.main.async { [weak player] in
            guard let player,
                  rendererID.isEmpty == false,
                  Self.identityIsCurrent(
                    player: player,
                    clockIdentity: expectedClockIdentity,
                    engineID: expectedEngineID,
                    sessionID: expectedSessionID,
                    episodeID: expectedEpisodeID,
                    generation: expectedGeneration
                  ),
                  ObjectIdentifier(clock) == expectedClockIdentity else { return }
            player.reportDanmakuClockBinding(
                clock: clock,
                sessionID: expectedSessionID,
                episodeID: expectedEpisodeID,
                engineID: expectedEngineID,
                generation: expectedGeneration,
                rendererID: rendererID,
                bindReason: reason
            )
        }
    }

    private func reportRendererMountedAsync(_ view: DanmakuDrawingView) {
        let expectedClockIdentity = clockIdentity
        let expectedEngineID = engineID
        let expectedSessionID = sessionID
        let expectedEpisodeID = episodeID
        let expectedGeneration = generation
        let expectedRendererID = view.rendererID
        DispatchQueue.main.async { [weak player, weak view] in
            guard let player,
                  let view,
                  view.rendererID == expectedRendererID,
                  Self.identityIsCurrent(
                    player: player,
                    clockIdentity: expectedClockIdentity,
                    engineID: expectedEngineID,
                    sessionID: expectedSessionID,
                    episodeID: expectedEpisodeID,
                    generation: expectedGeneration
                  ) else { return }
            let bounds = "\(Int(view.bounds.width.rounded()))x\(Int(view.bounds.height.rounded()))"
            player.reportDanmakuRenderDiagnostic(
                "renderer-mounted,sessionID=\(expectedSessionID),episodeID=\(expectedEpisodeID)," +
                "generation=\(expectedGeneration),engineID=\(expectedEngineID),rendererID=\(expectedRendererID),bounds=\(bounds)"
            )
            player.reportDanmakuRenderEvent(
                "DANMAKU_RENDERER_MOUNTED sessionID=\(expectedSessionID) episodeID=\(expectedEpisodeID) " +
                "generation=\(expectedGeneration) engineID=\(expectedEngineID) rendererID=\(expectedRendererID) bounds=\(bounds)"
            )
        }
    }

    func makeUIView(context: Context) -> DanmakuDrawingView {
        let view = DanmakuDrawingView()
        context.coordinator.record(
            player: player,
            clockIdentity: clockIdentity,
            engineID: engineID,
            sessionID: sessionID,
            episodeID: episodeID,
            generation: generation,
            revision: revision,
            enabled: showDanmaku
        )
        installCallbacks(on: view)
        let clock = player.playbackMediaClock
        view.update(
            clock: clock,
            comments: player.danmaku.map { DanmakuRenderItem(text: $0.text, offsetMs: Double($0.offsetMs)) },
            sessionID: sessionID,
            episodeID: episodeID,
            generation: generation,
            revision: revision,
            enabled: showDanmaku,
            engineID: engineID
        )
        reportClockBindingAsync(clock: clock, rendererID: view.rendererID, reason: "makeUIView")
        reportRendererMountedAsync(view)
        return view
    }

    func updateUIView(_ view: DanmakuDrawingView, context: Context) {
        let clock = player.playbackMediaClock
        guard context.coordinator.needsRefresh(
            clockIdentity: clockIdentity,
            engineID: engineID,
            sessionID: sessionID,
            episodeID: episodeID,
            generation: generation,
            revision: revision,
            enabled: showDanmaku
        ) else { return }
        context.coordinator.record(
            player: player,
            clockIdentity: clockIdentity,
            engineID: engineID,
            sessionID: sessionID,
            episodeID: episodeID,
            generation: generation,
            revision: revision,
            enabled: showDanmaku
        )
        installCallbacks(on: view)
        view.update(
            clock: clock,
            comments: player.danmaku.map { DanmakuRenderItem(text: $0.text, offsetMs: Double($0.offsetMs)) },
            sessionID: sessionID,
            episodeID: episodeID,
            generation: generation,
            revision: revision,
            enabled: showDanmaku,
            engineID: engineID
        )
        reportClockBindingAsync(clock: clock, rendererID: view.rendererID, reason: "updateUIView")
    }

    static func dismantleUIView(_ view: DanmakuDrawingView, coordinator: Coordinator) {
        let identity = coordinator.lifecycleIdentity
        let rendererID = view.rendererID
        let bounds = "\(Int(view.bounds.width.rounded()))x\(Int(view.bounds.height.rounded()))"
        let player = coordinator.player
        view.stop()
        DispatchQueue.main.async {
            guard let player else { return }
            let clockIdentity = identity.0
            let expectedEngineID = identity.1
            let expectedSessionID = identity.2
            let expectedEpisodeID = identity.3
            let expectedGeneration = identity.4
            let current = clockIdentity.map {
                Self.identityIsCurrent(
                    player: player,
                    clockIdentity: $0,
                    engineID: expectedEngineID,
                    sessionID: expectedSessionID,
                    episodeID: expectedEpisodeID,
                    generation: expectedGeneration
                )
            } ?? false
            player.reportDanmakuRenderEvent(
                "DANMAKU_RENDERER_DISMOUNTED sessionID=\(expectedSessionID) episodeID=\(expectedEpisodeID) " +
                "generation=\(expectedGeneration) engineID=\(expectedEngineID) rendererID=\(rendererID) " +
                "bounds=\(bounds) identityCurrent=\(current)"
            )
            if current {
                player.reportDanmakuRenderDiagnostic(
                    "renderer-disposed,sessionID=\(expectedSessionID),episodeID=\(expectedEpisodeID)," +
                    "generation=\(expectedGeneration),engineID=\(expectedEngineID),rendererID=\(rendererID),bounds=\(bounds)"
                )
            }
        }
    }
}

private final class DanmakuDisplayLinkProxy: NSObject {
    weak var target: DanmakuDrawingView?

    @objc func tick(_ link: CADisplayLink) {
        target?.displayLinkDidFire(link)
    }
}

/// Danmaku reads the active engine's PlaybackMediaClock directly. It does not
/// create AVSynchronizedLayer or observe AVPlayerItem, so the same scheduler is
/// valid when playback switches between AVPlayer and Sample Buffer engines.
private final class DanmakuDrawingView: UIView {
    private struct Flight {
        let id: Int
        let text: String
        let enteredAt: Double
        let lane: Int
        let width: CGFloat
        let duration: Double
    }

    var onDiagnostic: ((String) -> Void)?
    var onClockUnbind: ((PlaybackMediaClock, Int, String, Int, String, String) -> Void)?
    private let rendererInstanceID = UUID().uuidString
    var rendererID: String { rendererInstanceID }
    private var sourceClock: PlaybackMediaClock?
    private let animationContainer = CALayer()
    private var displayLink: CADisplayLink?
    private var displayLinkProxy: DanmakuDisplayLinkProxy?
    private var lastMediaTime: Double?
    private var anchorMediaTime: Double?
    private var anchorHostTime: CFTimeInterval = 0
    private var anchorRate: Double = 0

    private var enabled = true
    private var sourceSessionID = -1
    private var sourceEpisodeID = ""
    private var sourceEngineID = ""
    private var sourceGeneration = -1
    private var sourceRevision = -1
    private var sourceComments: [DanmakuRenderItem] = []
    private var scheduledFlights: [Flight] = []
    private var nextFlightIndex = 0
    private var activeLayers: [Int: (layer: CALayer, flight: Flight)] = [:]
    private var didReportFirstEmission = false
    private var didReportFirstDisplayLinkTick = false
    private var laneAvailable = [Double](repeating: 0, count: 4)
    private var lastBoundsSize = CGSize.zero

    private let crossingSeconds = DanmakuSchedulePolicy.crossingSeconds
    private let laneGap: CGFloat = 26
    private let font = UIFont.systemFont(ofSize: 13, weight: .regular)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        clipsToBounds = true
        animationContainer.frame = bounds
        layer.addSublayer(animationContainer)
    }

    required init?(coder: NSCoder) {
        fatalError("DanmakuDrawingView is programmatic only")
    }

    deinit {
        stop()
    }

    func update(
        clock: PlaybackMediaClock,
        comments: [DanmakuRenderItem],
        sessionID: Int,
        episodeID: String,
        generation: Int,
        revision: Int,
        enabled: Bool,
        engineID: String
    ) {
        let engineChanged = sourceEngineID != engineID
        if sourceClock !== clock {
            if let previousClock = sourceClock {
                onClockUnbind?(
                    previousClock, sourceSessionID, sourceEpisodeID, sourceGeneration,
                    rendererInstanceID, "clock-replaced"
                )
            }
            stopDisplayLink()
            sourceClock = clock
            lastMediaTime = nil
            didReportFirstDisplayLinkTick = false
            synchronizeAnimationClock(
                to: currentMediaSeconds,
                rate: max(0, Double(clock.rate))
            )
            startDisplayLink()
        }

        if engineChanged {
            sourceEngineID = engineID
            if sourceClock === clock {
                synchronizeAnimationClock(
                    to: currentMediaSeconds,
                    rate: max(0, Double(clock.rate))
                )
            }
            startDisplayLink()
        }

        let currentTime = currentMediaSeconds
        let wasEnabled = self.enabled
        self.enabled = enabled
        isHidden = !enabled

        let identityChanged = sourceSessionID != sessionID ||
            sourceEpisodeID != episodeID || engineChanged
        if identityChanged {
            didReportFirstDisplayLinkTick = false
            sourceSessionID = sessionID
            sourceEpisodeID = episodeID
        }
        let generationChanged = sourceGeneration != generation || identityChanged
        if generationChanged {
            sourceGeneration = generation
            sourceRevision = -1
            sourceComments = []
            scheduledFlights.removeAll(keepingCapacity: true)
            laneAvailable = [Double](repeating: 0, count: 4)
            nextFlightIndex = 0
            didReportFirstEmission = false
            removeActiveLayers()
        }

        if sourceRevision != revision {
            let oldCount = sourceComments.count
            sourceRevision = revision
            sourceComments = comments
            if bounds.width > 1 {
                if generationChanged || oldCount > comments.count {
                    rebuildSchedule(at: currentTime)
                } else if comments.count > oldCount {
                    appendSchedule(Array(comments.enumerated()).dropFirst(oldCount).map {
                        (offset: $0.offset, element: $0.element)
                    })
                    repositionCursor(at: currentTime)
                    advance(to: currentTime)
                }
            }
        }

        if enabled && !wasEnabled {
            rebuildSchedule(at: currentTime)
        } else if !enabled && wasEnabled {
            removeActiveLayers()
        }
        reportDiagnostic("updated")
    }

    func stop() {
        if let sourceClock {
            onClockUnbind?(
                sourceClock, sourceSessionID, sourceEpisodeID, sourceGeneration,
                rendererInstanceID, "renderer-stop"
            )
        }
        stopDisplayLink()
        sourceClock = nil
        lastMediaTime = nil
        anchorMediaTime = nil
        anchorHostTime = 0
        anchorRate = 0
        removeActiveLayers()
        reportDiagnostic("stopped")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, let sourceClock else {
            reportDiagnostic("window-detached")
            return
        }
        let mediaTime = currentMediaSeconds
        anchorMediaTime = nil
        synchronizeAnimationClock(
            to: mediaTime,
            rate: max(0, Double(sourceClock.rate))
        )
        lastMediaTime = mediaTime
        if enabled { advance(to: mediaTime) }
        reportDiagnostic("window-attached")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        animationContainer.frame = bounds
        CATransaction.commit()

        guard abs(bounds.width - lastBoundsSize.width) > 1 ||
              abs(bounds.height - lastBoundsSize.height) > 1 else { return }
        lastBoundsSize = bounds.size
        if sourceClock != nil { rebuildSchedule(at: currentMediaSeconds) }
        reportDiagnostic("layout-changed")
    }

    private var currentMediaSeconds: Double {
        let seconds = sourceClock?.currentTime.seconds ?? .nan
        return seconds.isFinite && seconds >= 0 ? seconds : 0
    }

    private func reportDiagnostic(_ phase: String) {
        let clockTime = sourceClock?.currentTime.seconds ?? .nan
        let clockTimeText = clockTime.isFinite ? String(format: "%.3f", clockTime) : "invalid"
        let clockRate = sourceClock.map { String(format: "%.3f", Double($0.rate)) } ?? "none"
        let report = [
            "phase=\(phase)",
            "window=\(window == nil ? "detached" : "attached")",
            "hidden=\(isHidden)",
            "alpha=\(String(format: "%.2f", Double(alpha)))",
            "frame=\(Int(frame.minX.rounded())),\(Int(frame.minY.rounded()))@\(Int(frame.width.rounded()))x\(Int(frame.height.rounded()))",
            "bounds=\(Int(bounds.width.rounded()))x\(Int(bounds.height.rounded()))",
            "comments=\(sourceComments.count)",
            "scheduled=\(scheduledFlights.count)",
            "activeLayers=\(activeLayers.count)",
            "displayLink=\(displayLink == nil ? "stopped" : "running")",
            "displayLinkPaused=\(displayLink?.isPaused ?? false)",
            "enabled=\(enabled)",
            "sessionID=\(sourceSessionID)",
            "episodeID=\(sourceEpisodeID)",
            "engineID=\(sourceEngineID)",
            "generation=\(sourceGeneration)",
            "revision=\(sourceRevision)",
            "danmakuClockID=\(sourceClock.map { String(describing: ObjectIdentifier($0)) } ?? "none")",
            "clockTime=\(clockTimeText)",
            "clockRate=\(clockRate)"
        ].joined(separator: ",")
        onDiagnostic?(report)
    }

    private func startDisplayLink() {
        if let displayLink {
            displayLink.isPaused = false
            return
        }
        let proxy = DanmakuDisplayLinkProxy()
        proxy.target = self
        let link = CADisplayLink(target: proxy, selector: #selector(DanmakuDisplayLinkProxy.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        link.add(to: .main, forMode: .common)
        displayLinkProxy = proxy
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        displayLinkProxy?.target = nil
        displayLinkProxy = nil
    }

    @objc fileprivate func displayLinkDidFire(_ link: CADisplayLink) {
        guard enabled, let sourceClock else { return }
        let hostNow = CACurrentMediaTime()
        let parentNow = layer.convertTime(hostNow, from: nil)
        let targetParentTime = layer.convertTime(max(link.targetTimestamp, hostNow), from: nil)
        let observedTime = currentMediaSeconds
        let observedRate = max(0, Double(sourceClock.rate))
        if !didReportFirstDisplayLinkTick {
            didReportFirstDisplayLinkTick = true
            onDiagnostic?(
                "DANMAKU_RENDER_TICK sessionID=\(sourceSessionID) episodeID=\(sourceEpisodeID) " +
                "engineID=\(sourceEngineID) mediaTime=\(String(format: "%.3f", observedTime)) " +
                "rate=\(String(format: "%.3f", observedRate)) displayLinkPaused=\(link.isPaused)"
            )
        }
        let predictedTime = anchorMediaTime.map {
            $0 + (parentNow - anchorHostTime) * anchorRate
        }
        let driftThreshold = max(0.30, 0.25 * max(1.0, observedRate))
        let rateChanged = abs(observedRate - anchorRate) > 0.001
        let clockDrifted = predictedTime.map {
            abs(observedTime - $0) > driftThreshold
        } ?? true

        if rateChanged || clockDrifted || anchorMediaTime == nil {
            // Re-anchor at the current parent-layer time. Never use the future
            // displayLink target as CAMediaTiming.beginTime.
            synchronizeAnimationClock(to: observedTime, rate: observedRate)
        }

        // The display link only adds newly due layers and checks the media
        // clock. Active comment positions are interpolated by Core Animation.
        let mediaTime = (anchorMediaTime ?? observedTime) +
            max(0, targetParentTime - anchorHostTime) * anchorRate
        if let previous = lastMediaTime, mediaTime < previous - 0.05 {
            rebuildSchedule(at: mediaTime)
        } else {
            advance(to: mediaTime)
        }
        lastMediaTime = mediaTime
    }

    /// The container's local time is the media timeline shared by AVPlayer and
    /// Sample Buffer playback; beginTime is expressed in its parent layer clock.
    private func synchronizeAnimationClock(to mediaTime: Double, rate: Double) {
        guard mediaTime.isFinite, mediaTime >= 0, rate.isFinite else { return }
        let parentNow = layer.convertTime(CACurrentMediaTime(), from: nil)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        animationContainer.speed = Float(max(0, rate))
        animationContainer.timeOffset = mediaTime
        animationContainer.beginTime = parentNow
        CATransaction.commit()

        anchorMediaTime = mediaTime
        anchorHostTime = parentNow
        anchorRate = max(0, rate)
    }

    private func removeActiveLayers() {
        for entry in activeLayers.values {
            entry.layer.removeAllAnimations()
            entry.layer.removeFromSuperlayer()
        }
        activeLayers.removeAll(keepingCapacity: true)
    }

    private func rebuildSchedule(at mediaTime: Double) {
        removeActiveLayers()
        scheduledFlights.removeAll(keepingCapacity: true)
        laneAvailable = [Double](repeating: 0, count: 4)
        nextFlightIndex = 0
        guard bounds.width > 1, !sourceComments.isEmpty else { return }

        appendSchedule(Array(sourceComments.enumerated()).map {
            (offset: $0.offset, element: $0.element)
        })
        sortSchedule()
        repositionCursor(at: mediaTime)
        advance(to: mediaTime)
    }

    private func appendSchedule(_ indexedItems: [(offset: Int, element: DanmakuRenderItem)]) {
        let screenWidth = bounds.width
        guard screenWidth > 1 else { return }

        for entry in indexedItems.sorted(by: { $0.element.offsetMs < $1.element.offsetMs }) {
            let text = entry.element.text.replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let textWidth = (text as NSString).size(withAttributes: [.font: font]).width
            guard textWidth > 1, textWidth <= screenWidth * 1.25 else { continue }

            let desired = max(0, entry.element.offsetMs / 1000)
            var lane = 0
            for candidate in 1..<laneAvailable.count {
                if max(laneAvailable[candidate], desired) < max(laneAvailable[lane], desired) {
                    lane = candidate
                }
            }
            let entered = max(desired, laneAvailable[lane])
            guard entered - desired <= 1.5 else { continue }

            let duration = crossingSeconds * (1 + Double(textWidth / screenWidth))
            laneAvailable[lane] = entered + crossingSeconds * Double(textWidth + laneGap) / Double(screenWidth)
            scheduledFlights.append(Flight(
                id: entry.offset,
                text: text,
                enteredAt: entered,
                lane: lane,
                width: textWidth,
                duration: duration
            ))
        }
        sortSchedule()
    }

    private func sortSchedule() {
        scheduledFlights.sort {
            if $0.enteredAt == $1.enteredAt { return $0.id < $1.id }
            return $0.enteredAt < $1.enteredAt
        }
    }

    private func repositionCursor(at mediaTime: Double) {
        let oldest = DanmakuSchedulePolicy.oldestRetainedEntry(mediaTime: mediaTime)
        var low = 0
        var high = scheduledFlights.count
        while low < high {
            let mid = (low + high) / 2
            if scheduledFlights[mid].enteredAt < oldest { low = mid + 1 } else { high = mid }
        }
        nextFlightIndex = low
    }

    private func advance(to mediaTime: Double) {
        guard enabled, sourceClock != nil, bounds.width > 1,
              mediaTime.isFinite, mediaTime >= 0 else { return }

        let expired = activeLayers.compactMap { id, value in
            value.flight.enteredAt + value.flight.duration <= mediaTime ? id : nil
        }
        for id in expired {
            activeLayers[id]?.layer.removeFromSuperlayer()
            activeLayers.removeValue(forKey: id)
        }

        while nextFlightIndex < scheduledFlights.count {
            let flight = scheduledFlights[nextFlightIndex]
            guard DanmakuSchedulePolicy.shouldSchedule(
                enteredAt: flight.enteredAt,
                mediaTime: mediaTime,
                rate: anchorRate
            ) else { break }
            nextFlightIndex += 1
            guard flight.enteredAt + flight.duration > mediaTime,
                  activeLayers[flight.id] == nil else { continue }
            addLayer(for: flight, mediaTime: mediaTime)
        }
    }

    private func renderedTextImage(for text: String, size: CGSize) -> CGImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = UIScreen.main.scale
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let shadow = NSShadow()
        shadow.shadowColor = UIColor.black.withAlphaComponent(0.72)
        shadow.shadowBlurRadius = 1.2
        shadow.shadowOffset = CGSize(width: 0.5, height: 0.8)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: UIColor.white.withAlphaComponent(0.76),
            .shadow: shadow
        ]
        return renderer.image { _ in
            (text as NSString).draw(
                at: CGPoint(x: 2, y: 2),
                withAttributes: attributes
            )
        }.cgImage
    }

    private func addLayer(for flight: Flight, mediaTime: Double) {
        let textHeight = font.lineHeight + 6
        let laneHeight = font.lineHeight + 8
        let laneBlockHeight = CGFloat(laneAvailable.count) * laneHeight
        let maxStartY = max(0, bounds.height - laneBlockHeight - 8)
        let danmakuStartRatio: CGFloat = 0.12
        let laneStartY = min(maxStartY, max(10, bounds.height * danmakuStartRatio))
        let y = laneStartY + CGFloat(flight.lane) * laneHeight
        let startX = bounds.width + flight.width / 2
        let endX = -flight.width / 2
        let imageSize = CGSize(
            width: ceil(flight.width + 8),
            height: ceil(textHeight)
        )
        guard let renderedText = renderedTextImage(for: flight.text, size: imageSize) else { return }

        let textLayer = CALayer()
        textLayer.contents = renderedText
        textLayer.contentsScale = UIScreen.main.scale
        textLayer.contentsGravity = .resize
        textLayer.bounds = CGRect(origin: .zero, size: imageSize)
        textLayer.position = CGPoint(x: endX, y: y + textHeight / 2)
        animationContainer.addSublayer(textLayer)

        let animation = CABasicAnimation(keyPath: "position.x")
        animation.fromValue = startX
        animation.toValue = endX
        // Core Animation treats beginTime == 0 as a special immediate-start value.
        animation.beginTime = max(1e-6, flight.enteredAt)
        animation.duration = flight.duration
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        animation.fillMode = .both
        animation.isRemovedOnCompletion = false
        animation.preferredFrameRateRange = CAFrameRateRange(
            minimum: 80,
            maximum: 120,
            preferred: 120
        )
        textLayer.add(animation, forKey: "danmaku.position.x")
        activeLayers[flight.id] = (textLayer, flight)
        if !didReportFirstEmission {
            didReportFirstEmission = true
            onDiagnostic?(
                "DANMAKU_RENDER_EMIT sessionID=\(sourceSessionID) episodeID=\(sourceEpisodeID) " +
                "generation=\(sourceGeneration) mediaTime=\(String(format: "%.3f", mediaTime)) " +
                "activeTracks=\(activeLayers.count) visibleCount=\(activeLayers.count) " +
                "overlayBounds=\(Int(bounds.width.rounded()))x\(Int(bounds.height.rounded()))"
            )
        }
    }
}

private enum DoubleSpeedHoldPromptState: Equatable {
    case swipeUpToLock, releaseToLock, swipeDownToExit, releaseToExit

    var isHighlighted: Bool {
        self == .releaseToLock || self == .releaseToExit
    }

    var title: String {
        switch self {
        case .swipeUpToLock: return "上滑锁定倍速"
        case .releaseToLock: return "松手锁定倍速"
        case .swipeDownToExit: return "下滑退出倍速"
        case .releaseToExit: return "松手退出倍速"
        }
    }
}

private struct DoubleSpeedHintPill: View {
    let state: DoubleSpeedHoldPromptState

    var body: some View {
        HStack(spacing: 7) {
            iconView
            Text(state.title)
                .font(.system(size: 14, weight: .medium))
        }
        .foregroundColor(state.isHighlighted ? Color.black.opacity(0.90) : Color.white.opacity(0.92))
        .padding(.horizontal, 20)
        .padding(.vertical, 11)
        .background(Capsule().fill(state.isHighlighted ? Color.white.opacity(0.76) : Color.black.opacity(0.45)))
        .animation(.easeInOut(duration: 0.14), value: state)
    }

    @ViewBuilder
    private var iconView: some View {
        switch state {
        case .swipeUpToLock:
            DoubleSpeedChevronStack(pointingUp: true)
        case .releaseToLock:
            Image(systemName: "lock.open").font(.system(size: 14, weight: .semibold))
        case .swipeDownToExit:
            DoubleSpeedChevronStack(pointingUp: false)
        case .releaseToExit:
            Image(systemName: "lock").font(.system(size: 14, weight: .semibold))
        }
    }
}

private struct DoubleSpeedChevronStack: View {
    let pointingUp: Bool

    var body: some View {
        let symbol = pointingUp ? "chevron.up" : "chevron.down"
        VStack(spacing: -5) {
            Image(systemName: symbol)
            Image(systemName: symbol)
        }
        .font(.system(size: 10, weight: .semibold))
    }
}

private struct DoubleSpeedBottomStatusView: View {
    let rate: Float

    var body: some View {
        HStack(spacing: 9) {
            DoubleSpeedFastForwardTriangles()
            HStack(spacing: 0) {
                Text(String(format: "%.1f", rate))
                    .foregroundColor(Color(red: 0.91, green: 0.50, blue: 0.14))
                    .font(.system(size: 16, weight: .semibold))
                Text(" 倍速快进中")
                    .foregroundColor(Color.white.opacity(0.94))
                    .font(.system(size: 15, weight: .medium))
            }
        }
    }
}

private struct DoubleSpeedFastForwardTriangles: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.20)) { context in
            let phase = Int(context.date.timeIntervalSinceReferenceDate / 0.20) % 3
            HStack(spacing: 2) {
                ForEach(0..<3, id: \.self) { index in
                    Image(systemName: "play.fill")
                        .font(.system(size: 9))
                        .foregroundColor(.white)
                        .opacity(opacity(for: index, phase: phase))
                        .animation(.easeInOut(duration: 0.16), value: phase)
                }
            }
            .frame(width: 28, alignment: .leading)
        }
    }

    private func opacity(for index: Int, phase: Int) -> Double {
        let offset = (index - phase + 3) % 3
        switch offset {
        case 0: return 1.0
        case 1: return 0.35
        default: return 0.08
        }
    }
}

/// Rounded, full-bodied play glyph drawn as an iOS 15-compatible vector path.
private struct RoundedPlayTriangle: Shape {
    var cornerRatio: CGFloat = 0.18

    func path(in rect: CGRect) -> Path {
        let sideScale = max(0.01, min(rect.width, rect.height))
        let k = min(max(cornerRatio, 0.04), 0.25)
        let sqrt3 = CGFloat(3.0).squareRoot()
        let virtualSide = sideScale / (1 - 2 * (sqrt3 - 1) * k)
        let radius = virtualSide * k
        let visualWidth = virtualSide * (sqrt3 / 2 - k)
        let leftX = rect.midX - visualWidth / 2
        let rightX = leftX + virtualSide * (sqrt3 / 2)
        let topLeft = CGPoint(x: leftX, y: rect.midY - virtualSide / 2)
        let bottomLeft = CGPoint(x: leftX, y: rect.midY + virtualSide / 2)
        let rightTip = CGPoint(x: rightX, y: rect.midY)

        var path = Path()
        path.move(to: CGPoint(x: leftX, y: rect.midY))
        path.addArc(tangent1End: topLeft, tangent2End: rightTip, radius: radius)
        path.addArc(tangent1End: rightTip, tangent2End: bottomLeft, radius: radius)
        path.addArc(tangent1End: bottomLeft, tangent2End: topLeft, radius: radius)
        path.closeSubpath()
        return path
    }
}

