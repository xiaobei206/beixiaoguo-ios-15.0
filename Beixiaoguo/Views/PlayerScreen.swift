import AVKit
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
                ForEach([0.75, 1.0, 1.25, 1.5, 2.0].map(Float.init), id: \.self) { rate in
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

private struct DanmakuOverlay: View {
    @ObservedObject var player: PlayerManager
    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                if player.showDanmaku {
                    ForEach(Array(player.danmaku.prefix(80).enumerated()), id: \.element.id) { index, item in
                        let elapsed = player.position - Double(item.offsetMs) / 1000
                        if elapsed >= 0 && elapsed < 8 && !item.text.isEmpty {
                            Text(item.text).font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
                                .shadow(color: .black.opacity(0.95), radius: 3, x: 1, y: 1)
                                .lineLimit(1).fixedSize()
                                .position(
                                    x: geometry.size.width + 130 - CGFloat(elapsed / 8) * (geometry.size.width + 300),
                                    y: CGFloat(index % 5) * 37 + 24
                                )
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).allowsHitTesting(false)
        }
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
