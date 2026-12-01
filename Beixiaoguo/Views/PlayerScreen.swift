import AVKit
import SwiftUI
import BeixiaoguoCore

struct PlayerScreen: View {
    @EnvironmentObject private var player: PlayerManager

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { player.dismiss() } label: {
                    Image(systemName: "chevron.down")
                        .font(.headline).padding(10)
                        .background(Color.secondary.opacity(0.12), in: Circle())
                }
                Spacer()
                VStack(spacing: 2) {
                    Text(player.currentTitle).font(.headline).lineLimit(1)
                    Text(player.currentEpisode.map { "第\($0.number)集" } ?? "")
                        .font(.caption).foregroundColor(.secondary)
                }
                Spacer()
                Menu {
                    ForEach([0.75, 1.0, 1.25, 1.5, 2.0].map(Float.init), id: \.self) { rate in
                        Button {
                            player.speed = rate
                        } label: {
                            Text(String(format: "%.2g×", rate))
                        }
                    }
                } label: {
                    Text(String(format: "%.2g×", player.speed))
                        .font(.subheadline.weight(.semibold))
                        .padding(10)
                        .background(Color.secondary.opacity(0.12), in: Capsule())
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            PlayerController(player: player.avPlayer)
                .frame(height: 270)
                .background(Color.black)

            if player.isLoading { ProgressView("正在获取播放地址…").padding() }
            if let error = player.errorMessage { InlineError(message: error).padding() }
            if let message = player.completionMessage {
                Text(message).font(.footnote).foregroundColor(.secondary).padding(.top, 10)
            }

            HStack(spacing: 18) {
                Button { player.previousEpisode() } label: {
                    Label("上一集", systemImage: "backward.end.fill")
                }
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
                Button { player.nextEpisode() } label: {
                    Label("下一集", systemImage: "forward.end.fill")
                }
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 22)
            .padding(.vertical, 18)

            Text("使用系统播放器控制。画中画是否可用取决于当前 iOS 版本、设备设置和播放状态。")
                .font(.caption2).foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 22)
            Spacer(minLength: 0)
        }
        .background(Color(uiColor: .systemBackground))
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
