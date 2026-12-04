import AVKit
import AVFoundation
import QuartzCore
import UIKit
import SwiftUI
import Combine
import BeixiaoguoCore

struct PlayerScreen: View {
    @EnvironmentObject private var player: PlayerManager
    @EnvironmentObject private var model: AppModel

    @State private var showCast = false
    @State private var showSearch = false
    @State private var isImmersiveMode = true
    @State private var controlsVisible = true
    @State private var dualLocked = false
    @State private var statusMessage: String?
    @State private var autoHideTask: Task<Void, Never>?

    private var shouldShowChrome: Bool {
        controlsVisible || !player.isPlaying || dualLocked || player.isLoading ||
        player.errorMessage != nil || player.completionMessage != nil ||
        !isImmersiveMode || showCast || showSearch || statusMessage != nil
    }

    private var hasStatusMessage: Bool {
        player.isLoading || !(player.errorMessage ?? "").isEmpty ||
        player.completionMessage != nil || statusMessage != nil
    }

    var body: some View {
        GeometryReader { geometry in
            playerStage(geometry: geometry)
        }
        .ignoresSafeArea()
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
        .overlay { castOverlay }
        .sheet(isPresented: $showSearch) {
            NavigationView {
                SearchView().environmentObject(model)
            }
            .navigationViewStyle(StackNavigationViewStyle())
        }
        .onAppear {
            controlsVisible = true
            scheduleAutoHide()
        }
        .onDisappear {
            autoHideTask?.cancel()
            PlayerOrientationPolicy.reset()
        }
        .onChange(of: player.isPlaying) { playing in
            if playing {
                scheduleAutoHide()
            } else {
                autoHideTask?.cancel()
                withAnimation(.easeInOut(duration: 0.18)) { controlsVisible = true }
            }
        }
        .onChange(of: dualLocked) { locked in
            if locked {
                controlsVisible = true
                autoHideTask?.cancel()
            } else {
                scheduleAutoHide()
            }
        }
        .onChange(of: isImmersiveMode) { immersive in
            if immersive {
                revealControls()
            } else {
                autoHideTask?.cancel()
                withAnimation(.easeInOut(duration: 0.18)) { controlsVisible = true }
            }
        }
        .onChange(of: showCast) { active in
            if active {
                controlsVisible = true
                autoHideTask?.cancel()
            } else {
                scheduleAutoHide()
            }
        }
        .onChange(of: showSearch) { active in
            if active {
                controlsVisible = true
                autoHideTask?.cancel()
            } else {
                scheduleAutoHide()
            }
        }
    }

    @ViewBuilder
    private var castOverlay: some View {
        if showCast {
            TVHandoffView(onDismiss: {
                withAnimation(.easeOut(duration: 0.18)) { showCast = false }
            })
            .environmentObject(player)
            .transition(.opacity)
            .zIndex(10)
        }
    }

    private func playerStage(geometry: GeometryProxy) -> some View {
        let size = geometry.size
        let isLandscape = size.width > size.height
        let topInset = max(geometry.safeAreaInsets.top, CGFloat(8))
        let minimumHorizontalInset: CGFloat = isLandscape ? 48 : 12
        let horizontalInset = max(max(geometry.safeAreaInsets.leading, geometry.safeAreaInsets.trailing), minimumHorizontalInset)
        let bottomInset = max(geometry.safeAreaInsets.bottom, CGFloat(12))

        // Top alignment is critical: a default ZStack centers intrinsic-height
        // toolbar views vertically, which puts the controls across the middle
        // of the video in both portrait and landscape.
        return ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            playerSurface(size: size)

            // Keep app-only controls in a compact top band. AVKit retains the
            // central transport controls, timeline, AirPlay and Picture in Picture.
            if shouldShowChrome {
                controlsOverlay(
                    size: size,
                    isLandscape: isLandscape,
                    topInset: topInset,
                    horizontalInset: horizontalInset
                )
            }

            if hasStatusMessage {
                statusOverlay(size: size, bottomInset: bottomInset)
            }
        }
        .frame(width: size.width, height: size.height)
        .background(Color.black)
    }

    private func playerSurface(size: CGSize) -> some View {
        ZStack {
            // Observe canvas taps inside AVPlayerViewController without adding
            // a SwiftUI gesture layer above AVKit's native controls.
            PlayerController(player: player.avPlayer) {
                handleCanvasTap()
            }
            .frame(width: size.width, height: size.height)
            .background(Color.black)

            DanmakuOverlay(player: player)
                .frame(width: size.width, height: size.height)
                .allowsHitTesting(false)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .background(Color.black)
        .contentShape(Rectangle())
        .allowsHitTesting(!dualLocked)
    }

    private func controlsOverlay(
        size: CGSize,
        isLandscape: Bool,
        topInset: CGFloat,
        horizontalInset: CGFloat
    ) -> some View {
        // AVKit owns the first/top control row. Keep our separate toolbar below
        // it so native close, PiP, AirPlay and transport controls stay unobstructed.
        let nativeControlClearance: CGFloat = isLandscape ? 42 : 82
        return header(isLandscape: isLandscape)
            .padding(.top, topInset + nativeControlClearance)
            .padding(.horizontal, horizontalInset)
            .frame(width: size.width, alignment: .top)
            .transition(.opacity)
            .zIndex(2)
    }

    private func statusOverlay(size: CGSize, bottomInset: CGFloat) -> some View {
        VStack {
            Spacer(minLength: 0)
            statusPanel()
                .padding(.horizontal, 18)
                .padding(.bottom, bottomInset + 14)
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .zIndex(3)
    }

    private func header(isLandscape: Bool) -> some View {
        HStack(spacing: 8) {
            Button {
                player.dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 32, height: 32)
                    .background(Color.white.opacity(0.12), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭播放器")

            VStack(alignment: .leading, spacing: 2) {
                Text(player.currentTitle.isEmpty ? "贝小果播放器" : player.currentTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Text(player.currentEpisode.map { "第\($0.number)集" } ?? "")
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.65))
                    .lineLimit(1)
            }
            .frame(maxWidth: isLandscape ? 135 : .infinity, alignment: .leading)

            if isLandscape {
                Spacer(minLength: 2)
                ClockBatteryPill()
                Spacer(minLength: 2)
            } else {
                Spacer(minLength: 0)
            }

            // Keep the right-side actions together with their own spacing.
            HStack(spacing: 8) {
            Menu {
                ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0, 4.0, 5.0].map(Float.init), id: \.self) { rate in
                    Button {
                        player.speed = rate
                    } label: {
                        if player.speed == rate {
                            Label(playbackRateText(rate), systemImage: "checkmark")
                        } else {
                            Text(playbackRateText(rate))
                        }
                    }
                }
            } label: {
                Text(playbackRateText(player.speed))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 40, height: 32)
                    .background(Color.white.opacity(0.12), in: Capsule())
            }
            .accessibilityLabel("播放倍速")

            Button {
                rotatePlayer(isLandscape: isLandscape)
            } label: {
                toolbarIcon("rotate.right")
            }
            .buttonStyle(.plain)
            .disabled(dualLocked)
            .opacity(dualLocked ? 0.42 : 1)
            .accessibilityLabel(isLandscape ? "切换为竖屏" : "切换为横屏")

            // Rotation locking only makes sense in landscape. The manual rotate
            // control remains visible in portrait to let the user enter landscape.
            if isLandscape {
                Button {
                    toggleDualLock(isLandscape: isLandscape)
                } label: {
                    toolbarIcon(dualLocked ? "lock.fill" : "lock.open")
                }
                .buttonStyle(.plain)
                .accessibilityLabel(dualLocked ? "解除触摸与方向双锁" : "同时锁定触摸与屏幕方向")
            }

            Button {
                controlsVisible = true
                autoHideTask?.cancel()
                showCast = true
            } label: {
                toolbarIcon("tv")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("局域网电视接力，不是 AirPlay")

            Menu {
                Button {
                    player.previousEpisode()
                } label: {
                    Label("上一集", systemImage: "backward.end.fill")
                }
                .disabled(player.currentIndex == 0)

                Button {
                    player.nextEpisode()
                } label: {
                    Label("下一集", systemImage: "forward.end.fill")
                }
                .disabled(player.currentEpisode == nil)

                if !player.availableDefinitions.isEmpty {
                    Menu("画质 · \(player.currentDefinition.isEmpty ? "自动" : player.currentDefinition)") {
                        ForEach(player.availableDefinitions, id: \.self) { quality in
                            Button {
                                player.changeQuality(to: quality)
                            } label: {
                                if player.currentDefinition == quality {
                                    Label(quality, systemImage: "checkmark")
                                } else {
                                    Text(quality)
                                }
                            }
                        }
                    }
                }

                Button {
                    player.chooseDanmaku(!player.showDanmaku)
                } label: {
                    Label(player.showDanmaku ? "关闭弹幕" : "开启弹幕", systemImage: "text.bubble")
                }

                Button {
                    showSearch = true
                } label: {
                    Label("搜索短剧", systemImage: "magnifyingglass")
                }

                Button {
                    isImmersiveMode.toggle()
                } label: {
                    Label(
                        isImmersiveMode ? "关闭控制栏自动隐藏" : "开启控制栏自动隐藏",
                        systemImage: isImmersiveMode ? "eye" : "eye.slash"
                    )
                }
            } label: {
                toolbarIcon("ellipsis")
            }
            .accessibilityLabel("更多播放器选项")
            }
        }
    }

    private func statusPanel() -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if player.isLoading {
                HStack(spacing: 8) {
                    ProgressView().tint(.white)
                    Text("正在获取播放地址…")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.88))
                }
            }
            if let error = player.errorMessage, !error.isEmpty {
                Text(error)
                    .font(.caption)
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let message = player.completionMessage {
                Text(message).font(.caption).foregroundColor(.white.opacity(0.82))
            }
            if let statusMessage {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func playbackRateText(_ rate: Float) -> String {
        let value = rate.rounded() == rate ? String(Int(rate)) : String(rate)
        return "\(value)×"
    }

    private func toolbarIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 13, weight: .semibold))
            .foregroundColor(.white)
            .frame(width: 32, height: 32)
            .background(Color.white.opacity(0.12), in: Circle())
    }

    private func rotatePlayer(isLandscape: Bool) {
        guard !dualLocked else { return }
        PlayerOrientationPolicy.rotate(toLandscape: !isLandscape, rotationLocked: false)
        isImmersiveMode = true
        revealControls()
    }

    private func toggleDualLock(isLandscape: Bool) {
        dualLocked.toggle()
        PlayerOrientationPolicy.setRotationLocked(dualLocked, landscape: isLandscape)
        if dualLocked {
            flashMessage("已同时锁定触摸与屏幕方向")
            controlsVisible = true
            autoHideTask?.cancel()
        } else {
            flashMessage("已解除触摸与屏幕方向双锁")
            scheduleAutoHide()
        }
    }

    private func handleCanvasTap() {
        if dualLocked {
            flashMessage("触摸已锁定，请点击顶部锁图标解除双锁")
        } else {
            revealControls()
        }
    }

    private func revealControls() {
        withAnimation(.easeInOut(duration: 0.18)) { controlsVisible = true }
        scheduleAutoHide()
    }

    private func scheduleAutoHide() {
        autoHideTask?.cancel()
        guard isImmersiveMode, player.isPlaying, !dualLocked, !showCast, !showSearch else {
            if !isImmersiveMode || !player.isPlaying || dualLocked || showCast || showSearch {
                withAnimation(.easeInOut(duration: 0.18)) { controlsVisible = true }
            }
            return
        }
        autoHideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled, player.isPlaying, isImmersiveMode,
                  !dualLocked, !showCast, !showSearch else { return }
            withAnimation(.easeInOut(duration: 0.25)) { controlsVisible = false }
        }
    }

    private func flashMessage(_ message: String) {
        withAnimation(.easeInOut(duration: 0.16)) {
            statusMessage = message
            controlsVisible = true
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_300_000_000)
            if statusMessage == message {
                withAnimation(.easeInOut(duration: 0.16)) { statusMessage = nil }
            }
        }
    }
}

private struct ClockBatteryPill: View {
    @State private var now = Date()
    @State private var batteryLevel = UIDevice.current.batteryLevel
    @State private var batteryState = UIDevice.current.batteryState
    private let ticker = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 5) {
            Text(timeText)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
            Image(systemName: batterySymbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(batteryTint)
            Text(batteryText)
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundColor(batteryTint)
            if batteryState == .charging || batteryState == .full {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(.white)
            }
        }
        .foregroundColor(.white.opacity(0.94))
        .padding(.horizontal, 9)
        .frame(height: 28)
        .background(Color.white.opacity(0.12), in: Capsule())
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
        .accessibilityElement(children: .combine)
        .accessibilityLabel("当前时间 \(timeText)，电量 \(batteryText)")
    }

    private var timeText: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: now)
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
        if percent < 20 { return Color(red: 0.96, green: 0.26, blue: 0.21) }
        if percent < 40 { return Color(red: 1.0, green: 0.76, blue: 0.03) }
        return .white
    }

    private func refreshBattery() {
        batteryLevel = UIDevice.current.batteryLevel
        batteryState = UIDevice.current.batteryState
    }
}

private struct DanmakuRenderItem {
    let text: String
    let offsetMs: Double
}

private struct DanmakuOverlay: UIViewRepresentable {
    @ObservedObject var player: PlayerManager

    func makeUIView(context: Context) -> DanmakuDrawingView {
        let view = DanmakuDrawingView()
        view.update(player: player.avPlayer,
                    comments: player.danmaku.map { DanmakuRenderItem(text: $0.text, offsetMs: Double($0.offsetMs)) },
                    generation: player.danmakuGeneration, revision: player.danmakuRevision,
                    enabled: player.showDanmaku)
        return view
    }

    func updateUIView(_ view: DanmakuDrawingView, context: Context) {
        view.update(player: player.avPlayer,
                    comments: player.danmaku.map { DanmakuRenderItem(text: $0.text, offsetMs: Double($0.offsetMs)) },
                    generation: player.danmakuGeneration, revision: player.danmakuRevision,
                    enabled: player.showDanmaku)
    }

    static func dismantleUIView(_ view: DanmakuDrawingView, coordinator: ()) {
        view.stop()
    }
}

/// Core Animation moves text layers; AVSynchronizedLayer ties each flight to video media time.
private final class DanmakuDrawingView: UIView {
    private struct Flight {
        let id: Int
        let text: String
        let enteredAt: Double
        let lane: Int
        let width: CGFloat
        let duration: Double
    }

    private weak var sourcePlayer: AVPlayer?
    private weak var sourceItem: AVPlayerItem?
    private var itemObservation: NSKeyValueObservation?
    private var timeObserver: Any?
    private var timeJumpObserver: NSObjectProtocol?
    private var synchronizedLayer: AVSynchronizedLayer?

    private var enabled = true
    private var sourceGeneration = -1
    private var sourceRevision = -1
    private var sourceComments: [DanmakuRenderItem] = []
    private var scheduledFlights: [Flight] = []
    private var nextFlightIndex = 0
    private var activeLayers: [Int: (layer: CATextLayer, exitTime: Double)] = [:]
    private var laneAvailable = [Double](repeating: 0, count: 4)
    private var lastBoundsSize = CGSize.zero

    private let crossingSeconds = 7.0
    private let laneGap: CGFloat = 26
    private let font = UIFont.systemFont(ofSize: 13, weight: .regular)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        clipsToBounds = true
    }

    required init?(coder: NSCoder) {
        fatalError("DanmakuDrawingView is programmatic only")
    }

    deinit {
        detachItem()
        itemObservation?.invalidate()
    }

    func update(player: AVPlayer, comments: [DanmakuRenderItem], generation: Int, revision: Int, enabled: Bool) {
        if sourcePlayer !== player {
            detachItem()
            itemObservation?.invalidate()
            sourcePlayer = player
            itemObservation = player.observe(\.currentItem, options: [.initial, .new]) { [weak self, weak player] _, _ in
                DispatchQueue.main.async {
                    guard let self = self, let player = player else { return }
                    self.bind(to: player.currentItem)
                }
            }
        }

        let wasEnabled = self.enabled
        self.enabled = enabled
        isHidden = !enabled

        let generationChanged = sourceGeneration != generation
        if generationChanged {
            sourceGeneration = generation
            sourceRevision = -1
            sourceComments = []
            scheduledFlights.removeAll(keepingCapacity: true)
            laneAvailable = [Double](repeating: 0, count: 4)
            nextFlightIndex = 0
            removeActiveLayers()
        }

        if sourceRevision != revision {
            let oldCount = sourceComments.count
            sourceRevision = revision
            sourceComments = comments
            if bounds.width > 1 {
                if generationChanged || oldCount > comments.count {
                    rebuildSchedule(at: player.currentTime().seconds)
                } else if comments.count > oldCount {
                    appendSchedule(Array(comments.enumerated()).dropFirst(oldCount).map {
                        (offset: $0.offset, element: $0.element)
                    })
                    repositionCursor(at: player.currentTime().seconds)
                    advance(to: player.currentTime().seconds)
                }
            }
        }

        if sourceItem !== player.currentItem { bind(to: player.currentItem) }
        if enabled && !wasEnabled {
            rebuildSchedule(at: player.currentTime().seconds)
        } else if !enabled && wasEnabled {
            removeActiveLayers()
        }
    }

    func stop() {
        itemObservation?.invalidate()
        itemObservation = nil
        detachItem()
        sourcePlayer = nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard abs(bounds.width - lastBoundsSize.width) > 1 ||
              abs(bounds.height - lastBoundsSize.height) > 1 else { return }
        lastBoundsSize = bounds.size
        synchronizedLayer?.frame = bounds
        if sourceItem != nil { rebuildSchedule(at: sourcePlayer?.currentTime().seconds ?? 0) }
    }

    private func bind(to item: AVPlayerItem?) {
        guard sourceItem !== item else { return }
        detachItem()
        sourceItem = item
        guard let item = item, let player = sourcePlayer else { return }

        let syncLayer = AVSynchronizedLayer(playerItem: item)
        syncLayer.frame = bounds
        syncLayer.masksToBounds = true
        layer.addSublayer(syncLayer)
        synchronizedLayer = syncLayer

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.1, preferredTimescale: 600), queue: .main
        ) { [weak self] time in self?.advance(to: time.seconds) }

        timeJumpObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemTimeJumped, object: item, queue: .main
        ) { [weak self, weak player] _ in
            guard let self = self else { return }
            self.rebuildSchedule(at: player?.currentTime().seconds ?? 0)
        }

        rebuildSchedule(at: player.currentTime().seconds)
    }

    private func detachItem() {
        if let observer = timeObserver, let player = sourcePlayer { player.removeTimeObserver(observer) }
        timeObserver = nil
        if let observer = timeJumpObserver { NotificationCenter.default.removeObserver(observer) }
        timeJumpObserver = nil
        synchronizedLayer?.removeFromSuperlayer()
        synchronizedLayer = nil
        sourceItem = nil
        removeActiveLayers()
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
                if max(laneAvailable[candidate], desired) < max(laneAvailable[lane], desired) { lane = candidate }
            }
            let entered = max(desired, laneAvailable[lane])
            guard entered - desired <= 1.5 else { continue }

            let duration = crossingSeconds * (1 + Double(textWidth / screenWidth))
            laneAvailable[lane] = entered + crossingSeconds * Double(textWidth + laneGap) / Double(screenWidth)
            scheduledFlights.append(Flight(id: entry.offset, text: text, enteredAt: entered,
                                           lane: lane, width: textWidth, duration: duration))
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
        let oldest = max(0, mediaTime - crossingSeconds * 2.3)
        var low = 0
        var high = scheduledFlights.count
        while low < high {
            let mid = (low + high) / 2
            if scheduledFlights[mid].enteredAt < oldest { low = mid + 1 } else { high = mid }
        }
        nextFlightIndex = low
    }

    private func advance(to mediaTime: Double) {
        guard enabled, synchronizedLayer != nil, bounds.width > 1,
              mediaTime.isFinite, mediaTime >= 0 else { return }

        let expired = activeLayers.compactMap { id, value in value.exitTime <= mediaTime ? id : nil }
        for id in expired {
            activeLayers[id]?.layer.removeAllAnimations()
            activeLayers[id]?.layer.removeFromSuperlayer()
            activeLayers.removeValue(forKey: id)
        }

        while nextFlightIndex < scheduledFlights.count {
            let flight = scheduledFlights[nextFlightIndex]
            guard flight.enteredAt <= mediaTime + 0.20 else { break }
            nextFlightIndex += 1
            guard flight.enteredAt + flight.duration > mediaTime,
                  activeLayers[flight.id] == nil else { continue }
            if let syncLayer = synchronizedLayer { addLayer(for: flight, to: syncLayer) }
        }
    }

    private func addLayer(for flight: Flight, to syncLayer: AVSynchronizedLayer) {
        let screenWidth = bounds.width
        let textHeight = font.lineHeight + 6
        let laneHeight = font.lineHeight + 8
        let y = 10 + CGFloat(flight.lane) * laneHeight

        let textLayer = CATextLayer()
        textLayer.string = flight.text
        textLayer.font = font
        textLayer.fontSize = font.pointSize
        textLayer.alignmentMode = .left
        textLayer.isWrapped = false
        textLayer.contentsScale = UIScreen.main.scale
        textLayer.foregroundColor = UIColor.white.withAlphaComponent(0.76).cgColor
        textLayer.shadowColor = UIColor.black.withAlphaComponent(0.72).cgColor
        textLayer.shadowOpacity = 1
        textLayer.shadowRadius = 1.2
        textLayer.shadowOffset = CGSize(width: 0.5, height: 0.8)
        textLayer.bounds = CGRect(x: 0, y: 0, width: flight.width + 2, height: textHeight)
        textLayer.position = CGPoint(x: screenWidth + flight.width / 2, y: y + textHeight / 2)
        syncLayer.addSublayer(textLayer)

        let fadeInFraction = Double(screenWidth * 0.10 / (screenWidth + flight.width))
        let fadeOutFraction = Double(screenWidth * 0.16 / (screenWidth + flight.width))
        let move = CABasicAnimation(keyPath: "position.x")
        move.fromValue = screenWidth + flight.width / 2
        move.toValue = -flight.width / 2
        move.timingFunction = CAMediaTimingFunction(name: .linear)

        let opacity = CAKeyframeAnimation(keyPath: "opacity")
        opacity.values = [0, 1, 1, 0]
        opacity.keyTimes = [0, NSNumber(value: fadeInFraction), NSNumber(value: 1 - fadeOutFraction), 1]

        let group = CAAnimationGroup()
        group.animations = [move, opacity]
        group.duration = flight.duration
        group.beginTime = AVCoreAnimationBeginTimeAtZero + flight.enteredAt
        group.timingFunction = CAMediaTimingFunction(name: .linear)
        group.fillMode = .both
        group.isRemovedOnCompletion = false
        textLayer.add(group, forKey: "danmaku.flight")
        activeLayers[flight.id] = (textLayer, flight.enteredAt + flight.duration)
    }
}

private struct PlayerController: UIViewControllerRepresentable {
    let player: AVPlayer
    let onCanvasTap: () -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onCanvasTap: () -> Void

        init(onCanvasTap: @escaping () -> Void) {
            self.onCanvasTap = onCanvasTap
        }

        @objc func handleCanvasTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended else { return }
            onCanvasTap()
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // AVKit must receive the same canvas tap to reveal its own controls.
            true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldReceive touch: UITouch
        ) -> Bool {
            // Leave native buttons and sliders entirely to AVKit.
            var candidate = touch.view
            while let view = candidate {
                if view is UIControl { return false }
                candidate = view.superview
            }
            return true
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onCanvasTap: onCanvasTap)
    }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        // Always preserve the complete source frame; black bars are intentional.
        controller.videoGravity = .resizeAspect
        controller.showsPlaybackControls = true
        controller.allowsPictureInPicturePlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        controller.updatesNowPlayingInfoCenter = true

        // Load AVKit's view hierarchy before asking for its optional overlay view.
        controller.loadViewIfNeeded()

        let canvasTap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleCanvasTap(_:))
        )
        canvasTap.delegate = context.coordinator
        canvasTap.cancelsTouchesInView = false
        canvasTap.delaysTouchesBegan = false
        canvasTap.delaysTouchesEnded = false
        // Observe the controller's root view rather than relying on
        // contentOverlayView hit-testing, which can miss canvas taps on some
        // AVKit/iOS 15 layouts. This recognizer never cancels or delays touches,
        // recognizes simultaneously with AVKit, and the delegate excludes native
        // UIControls, so play/pause, the timeline, AirPlay and PiP keep ownership.
        controller.view.addGestureRecognizer(canvasTap)
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        context.coordinator.onCanvasTap = onCanvasTap
        if controller.player !== player { controller.player = player }
        controller.videoGravity = .resizeAspect
    }
}
