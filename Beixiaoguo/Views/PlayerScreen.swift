import AVKit
import AVFoundation
import QuartzCore
import UIKit
import SwiftUI
import BeixiaoguoCore

struct PlayerScreen: View {
    @EnvironmentObject private var player: PlayerManager
    @State private var showCast = false
    @State private var isNativeFullscreen = false

    var body: some View {
        Group {
            if isNativeFullscreen { expandedPlayer } else { inlinePlayer }
        }
        .background(Color.black)
        .preferredColorScheme(.dark)
        .overlay {
            if showCast {
                TVHandoffView(onDismiss: {
                    withAnimation(.easeOut(duration: 0.18)) { showCast = false }
                })
                .environmentObject(player)
                .transition(.opacity)
                .zIndex(10)
            }
        }
    }

    private var inlinePlayer: some View {
        VStack(spacing: 0) {
            header
            ZStack {
                PlayerController(player: player.avPlayer)
                DanmakuOverlay(player: player)
            }
            .frame(height: UIScreen.main.bounds.width * 9 / 16)
            .frame(maxWidth: .infinity)
            .background(Color.black)
            .clipped()
            .overlay(alignment: .topTrailing) {
                Button {
                    withAnimation(.easeInOut(duration: 0.20)) { isNativeFullscreen = true }
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 36, height: 36)
                        .background(Color.black.opacity(0.62), in: Circle())
                }
                .padding(10)
                .accessibilityLabel("全屏播放")
            }

            if player.isLoading { ProgressView("正在获取播放地址…").padding(.top, 14) }
            if let error = player.errorMessage { InlineError(message: error).padding(.horizontal, 14).padding(.top, 10) }
            if let message = player.completionMessage {
                Text(message).font(.footnote).foregroundColor(.secondary).padding(.top, 10)
            }
            timeline
            actionRow
            Spacer(minLength: 0)
        }
        .background(Color(uiColor: .systemBackground))
    }

    /// Reuses the same AVPlayer; this changes its presentation, never reloads the stream.
    private var expandedPlayer: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            PlayerController(player: player.avPlayer).ignoresSafeArea()
            DanmakuOverlay(player: player).ignoresSafeArea()

            VStack {
                HStack(spacing: 12) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.20)) { isNativeFullscreen = false }
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white).frame(width: 38, height: 38)
                            .background(Color.black.opacity(0.58), in: Circle())
                    }
                    .accessibilityLabel("退出全屏")
                    Spacer()
                    AirPlayRoutePicker().frame(width: 42, height: 38)
                        .background(Color.black.opacity(0.58), in: Capsule())
                        .accessibilityLabel("AirPlay")
                    Button { showCast = true } label: {
                        Image(systemName: "tv").font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.white).frame(width: 42, height: 38)
                            .background(Color.black.opacity(0.58), in: Capsule())
                    }
                    .accessibilityLabel("交给局域网电视播放")
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .ignoresSafeArea()
        .statusBarHidden(true)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button { player.dismiss() } label: {
                Image(systemName: "chevron.down").font(.headline).padding(10)
                    .background(Color.white.opacity(0.10), in: Circle())
            }
            Spacer(minLength: 8)
            VStack(spacing: 3) {
                Text(player.currentTitle).font(.headline).lineLimit(1)
                Text(player.currentEpisode.map { "第\($0.number)集" } ?? "")
                    .font(.caption).foregroundColor(.secondary)
            }
            Spacer(minLength: 8)
            Menu {
                ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0, 4.0, 5.0].map(Float.init), id: \.self) { rate in
                    Button(String(format: "%.2g×", rate)) { player.speed = rate }
                }
            } label: {
                Text(String(format: "%.2g×", player.speed)).font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 11).padding(.vertical, 8)
                    .background(Color.white.opacity(0.10), in: Capsule())
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
    }

    private var timeline: some View {
        VStack(spacing: 3) {
            Slider(value: Binding(get: { player.position }, set: { player.seek(to: $0) }),
                   in: 0...max(player.duration, 1))
                .tint(.orange)
            HStack {
                Text(Self.time(player.position))
                Spacer()
                Text(Self.time(player.duration))
            }
            .font(.caption2.monospacedDigit()).foregroundColor(.secondary)
        }
        .padding(.horizontal, 18).padding(.top, 13)
    }

    private var actionRow: some View {
        VStack(spacing: 16) {
            HStack(spacing: 9) {
                Toggle(isOn: Binding(get: { player.showDanmaku }, set: { player.chooseDanmaku($0) })) {
                    Label("弹幕", systemImage: "text.bubble").font(.subheadline)
                }
                .toggleStyle(SwitchToggleStyle(tint: .orange))
                .fixedSize()

                Spacer(minLength: 2)

                Button { player.togglePlayback() } label: {
                    Label(player.isPlaying ? "暂停" : "播放",
                          systemImage: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.subheadline.weight(.medium))
                }
                .accessibilityLabel(player.isPlaying ? "暂停播放" : "继续播放")

                AirPlayRoutePicker().frame(width: 36, height: 34).accessibilityLabel("AirPlay")

                Button { showCast = true } label: {
                    Label("投屏", systemImage: "tv").font(.subheadline.weight(.medium))
                }
                .disabled(player.currentEpisode == nil)
            }

            HStack {
                Button { player.previousEpisode() } label: { Label("上一集", systemImage: "backward.end.fill") }
                    .disabled(player.currentIndex == 0)
                Spacer()
                if !player.availableDefinitions.isEmpty {
                    Menu {
                        ForEach(player.availableDefinitions, id: \.self) { quality in
                            Button(quality) { player.changeQuality(to: quality) }
                        }
                    } label: {
                        Label(player.currentDefinition.isEmpty ? "画质" : player.currentDefinition,
                              systemImage: "slider.horizontal.3")
                    }
                }
                Spacer()
                Button { player.nextEpisode() } label: { Label("下一集", systemImage: "forward.end.fill") }
            }
            .font(.subheadline.weight(.medium))
        }
        .padding(.horizontal, 18).padding(.top, 19)
    }

    private static func time(_ value: Double) -> String {
        guard value.isFinite else { return "00:00" }
        let total = max(0, Int(value))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

private struct AirPlayRoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView(frame: .zero)
        view.tintColor = .white
        view.activeTintColor = .systemOrange
        view.prioritizesVideoDevices = true
        return view
    }
    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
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

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.showsPlaybackControls = true
        controller.allowsPictureInPicturePlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        controller.updatesNowPlayingInfoCenter = true
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player { controller.player = player }
    }
}
