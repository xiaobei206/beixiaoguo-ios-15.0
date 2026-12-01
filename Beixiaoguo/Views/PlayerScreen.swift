import AVKit
import UIKit
import SwiftUI
import BeixiaoguoCore

struct PlayerScreen: View {
    @EnvironmentObject private var player: PlayerManager
    @State private var showCast = false

    var body: some View {
        VStack(spacing: 0) {
            header
            ZStack {
                PlayerController(player: player.avPlayer)
                DanmakuOverlay(player: player)
            }
            .frame(height: UIScreen.main.bounds.width * 9 / 16)
            .background(Color.black).clipped()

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
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showCast) { TVHandoffView().environmentObject(player) }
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
            HStack(spacing: 13) {
                Toggle(isOn: Binding(get: { player.showDanmaku }, set: { player.chooseDanmaku($0) })) {
                    Label("弹幕", systemImage: "text.bubble").font(.subheadline)
                }
                .toggleStyle(SwitchToggleStyle(tint: .orange)).fixedSize()
                Spacer()
                Button { showCast = true } label: {
                    Label("投屏", systemImage: "airplayvideo").font(.subheadline.weight(.medium))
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
        .padding(.horizontal, 20).padding(.top, 19)
    }

    private static func time(_ value: Double) -> String {
        guard value.isFinite else { return "00:00" }
        let total = max(0, Int(value))
        return String(format: "%02d:%02d", total / 60, total % 60)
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
        view.update(
            player: player.avPlayer,
            comments: player.danmaku.map { DanmakuRenderItem(text: $0.text, offsetMs: Double($0.offsetMs)) },
            generation: player.danmakuGeneration,
            revision: player.danmakuRevision,
            enabled: player.showDanmaku
        )
        return view
    }

    func updateUIView(_ view: DanmakuDrawingView, context: Context) {
        view.update(
            player: player.avPlayer,
            comments: player.danmaku.map { DanmakuRenderItem(text: $0.text, offsetMs: Double($0.offsetMs)) },
            generation: player.danmakuGeneration,
            revision: player.danmakuRevision,
            enabled: player.showDanmaku
        )
    }

    static func dismantleUIView(_ view: DanmakuDrawingView, coordinator: ()) {
        view.stop()
    }
}

private final class DanmakuDisplayLinkTarget: NSObject {
    weak var view: DanmakuDrawingView?

    @objc func tick(_ link: CADisplayLink) {
        view?.displayTick(link)
    }
}

/// A time-synchronised, low-overhead four-lane renderer. Position comes from AVPlayer media time,
/// not wall-clock timers, so pause/seek/slow-motion keep comments aligned with the video.
private final class DanmakuDrawingView: UIView {
    private struct Flight {
        let text: String
        let enteredAt: Double
        let lane: Int
        let width: CGFloat
    }

    private weak var sourcePlayer: AVPlayer?
    private var playerObservation: NSKeyValueObservation?
    private var displayLink: CADisplayLink?
    private var displayLinkTarget: DanmakuDisplayLinkTarget?
    private var enabled = true
    private var sourceGeneration = -1
    private var sourceRevision = -1
    private var sourceComments: [DanmakuRenderItem] = []
    private var flights: [Flight] = []
    private var laneAvailable = [Double](repeating: 0, count: 4)
    private var lastLayoutWidth: CGFloat = 0

    private let crossingSeconds = 7.0
    private let laneGap: CGFloat = 26
    private let font = UIFont.systemFont(ofSize: 13, weight: .regular)
    private lazy var textAttributes: [NSAttributedString.Key: Any] = [.font: font]
    private lazy var shadow: NSShadow = {
        let value = NSShadow()
        value.shadowColor = UIColor.black.withAlphaComponent(0.22)
        value.shadowBlurRadius = 1.0
        value.shadowOffset = CGSize(width: 0.5, height: 0.75)
        return value
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    required init?(coder: NSCoder) {
        fatalError("DanmakuDrawingView is programmatic only")
    }

    deinit {
        displayLink?.invalidate()
        playerObservation?.invalidate()
    }

    func update(player: AVPlayer, comments: [DanmakuRenderItem], generation: Int, revision: Int, enabled: Bool) {
        if sourcePlayer !== player {
            playerObservation?.invalidate()
            sourcePlayer = player
            playerObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] item, _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.displayLink?.isPaused = !self.enabled || item.timeControlStatus != .playing
                    self.setNeedsDisplay()
                }
            }
            if displayLink == nil {
                let target = DanmakuDisplayLinkTarget()
                target.view = self
                displayLinkTarget = target
                let link = CADisplayLink(target: target, selector: #selector(DanmakuDisplayLinkTarget.tick(_:)))
                link.preferredFramesPerSecond = 24
                link.add(to: .main, forMode: .common)
                displayLink = link
            }
        }

        self.enabled = enabled
        isHidden = !enabled
        displayLink?.isPaused = !enabled || player.timeControlStatus != .playing

        let generationChanged = sourceGeneration != generation
        if generationChanged {
            sourceGeneration = generation
            sourceRevision = -1
            sourceComments = []
            clearSchedule()
        }

        if sourceRevision != revision {
            let oldCount = sourceComments.count
            sourceRevision = revision
            sourceComments = comments
            if bounds.width > 1 {
                if generationChanged || oldCount > comments.count {
                    rebuildAllFlights()
                } else if comments.count > oldCount {
                    schedule(Array(comments.dropFirst(oldCount)))
                }
            }
            setNeedsDisplay()
        }
    }

    func stop() {
        displayLink?.invalidate()
        displayLink = nil
        displayLinkTarget?.view = nil
        displayLinkTarget = nil
        playerObservation?.invalidate()
        playerObservation = nil
        sourcePlayer = nil
    }

    func displayTick(_ link: CADisplayLink) {
        guard enabled, sourcePlayer?.timeControlStatus == .playing else { return }
        setNeedsDisplay()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard abs(bounds.width - lastLayoutWidth) > 1 else { return }
        lastLayoutWidth = bounds.width
        rebuildAllFlights()
    }

    private func clearSchedule() {
        flights.removeAll(keepingCapacity: true)
        laneAvailable = [Double](repeating: 0, count: 4)
    }

    private func rebuildAllFlights() {
        clearSchedule()
        guard bounds.width > 1, !sourceComments.isEmpty else {
            setNeedsDisplay()
            return
        }
        schedule(sourceComments)
        setNeedsDisplay()
    }

    private func schedule(_ comments: [DanmakuRenderItem]) {
        let width = bounds.width
        guard width > 1 else { return }
        let attributes = textAttributes
        for item in comments.sorted(by: { $0.offsetMs < $1.offsetMs }) {
            let text = item.text.replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let textWidth = (text as NSString).size(withAttributes: attributes).width
            guard textWidth > 1, textWidth <= width * 1.25 else { continue }

            let desired = max(0, item.offsetMs / 1000)
            var lane = 0
            for candidate in 1..<laneAvailable.count {
                if max(laneAvailable[candidate], desired) < max(laneAvailable[lane], desired) {
                    lane = candidate
                }
            }
            let entered = max(desired, laneAvailable[lane])
            // Keep comments readable instead of stacking dozens of them into the same instant.
            guard entered - desired <= 1.5 else { continue }
            laneAvailable[lane] = entered + crossingSeconds * Double(textWidth + laneGap) / Double(width)
            flights.append(Flight(text: text, enteredAt: entered, lane: lane, width: textWidth))
        }
        flights.sort { $0.enteredAt < $1.enteredAt }
    }

    override func draw(_ rect: CGRect) {
        guard enabled, bounds.width > 1, let player = sourcePlayer,
              let context = UIGraphicsGetCurrentContext() else { return }
        let mediaTime = player.currentTime().seconds
        guard mediaTime.isFinite, mediaTime >= 0 else { return }

        // Binary-search the oldest potentially visible comment. At each frame we only draw active flights.
        let oldest = max(0, mediaTime - crossingSeconds * 2.3)
        var low = 0
        var high = flights.count
        while low < high {
            let mid = (low + high) / 2
            if flights[mid].enteredAt < oldest { low = mid + 1 } else { high = mid }
        }

        let screenWidth = bounds.width
        let laneHeight = font.lineHeight + 8
        context.saveGState()
        for index in low..<flights.count {
            let flight = flights[index]
            if flight.enteredAt > mediaTime { break }
            let elapsed = mediaTime - flight.enteredAt
            let visibleDuration = crossingSeconds * (1 + Double(flight.width / screenWidth))
            guard elapsed >= 0, elapsed < visibleDuration else { continue }

            let x = screenWidth - CGFloat(elapsed / crossingSeconds) * screenWidth
            let rightEdge = x + flight.width
            let fadeIn = max(1, screenWidth * 0.10)
            let fadeOut = max(2.5, screenWidth * 0.16)
            let alpha = min((screenWidth - x) / fadeIn, rightEdge / fadeOut).clamped(to: 0...1)
            guard alpha > 0 else { continue }

            let y = 10 + CGFloat(flight.lane) * laneHeight
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: UIColor.white.withAlphaComponent(0.70),
                .strokeColor: UIColor.black.withAlphaComponent(0.32),
                .strokeWidth: -1.1,
                .shadow: shadow
            ]
            context.setAlpha(alpha)
            (flight.text as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: attributes)
        }
        context.restoreGState()
    }
}

private extension CGFloat {
    func clamped(to range: ClosedRange<CGFloat>) -> CGFloat {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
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
        return controller
    }
    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player { controller.player = player }
    }
}
