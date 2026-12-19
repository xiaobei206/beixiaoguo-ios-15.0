import SwiftUI
import BeixiaoguoCore

/// Compact, Android-style local-TV chooser presented as a card over the player.
struct TVHandoffView: View {
    @EnvironmentObject private var player: PlayerManager
    @EnvironmentObject private var model: AppModel
    @StateObject private var manager = TVHandoffManager()
    @State private var sendingID: String?
    @State private var resultMessage: String?
    @State private var resultAccepted = false
    @State private var scanning = false
    @State private var searchTask: Task<Void, Never>?
    @State private var sendTask: Task<Void, Never>?
    @State private var autoDismissTask: Task<Void, Never>?

    let onDismiss: () -> Void

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.opacity(0.62).ignoresSafeArea()
                    .onTapGesture { onDismiss() }

                card
                    .frame(maxWidth: 360)
                    .frame(maxHeight: min(560, max(geometry.size.height - 40, 320)))
                    .padding(.horizontal, 22)
                    .shadow(color: .black.opacity(0.38), radius: 26, y: 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { search() }
        .onDisappear {
            searchTask?.cancel()
            sendTask?.cancel()
            autoDismissTask?.cancel()
            manager.stopDiscovery()
        }
        .onChange(of: manager.devices.map(\.id)) { ids in
            if !ids.isEmpty {
                scanning = false
                searchTask?.cancel()
                if resultMessage?.contains("暂时没有发现") == true { resultMessage = nil }
            }
        }
        .onChange(of: manager.errorMessage) { value in
            guard let value = value, !value.isEmpty else {
                if resultMessage?.contains("正在等待网络或本地网络权限") == true {
                    resultMessage = nil
                }
                return
            }
            if value.contains("正在等待网络或本地网络权限") {
                resultAccepted = false
                resultMessage = value
                return
            }
            scanning = false
            searchTask?.cancel()
            resultAccepted = false
            resultMessage = value
        }
        .preferredColorScheme(.dark)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 11) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 42, height: 42)
                    .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 13, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text("选择接力设备").font(.title3.bold()).foregroundColor(.primary)
                    Text("附近可接力的手机和电视").font(.caption).foregroundColor(.secondary)
                }
                Spacer(minLength: 6)
                Button { onDismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white.opacity(0.82))
                        .frame(width: 32, height: 32)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .accessibilityLabel("关闭")
            }

            Text("搜索开启接力服务的手机或电视，将剧集、集数和播放进度交接到目标设备。")
                .font(.subheadline).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let resultMessage = resultMessage {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: resultAccepted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundColor(resultAccepted ? .green : .orange).padding(.top, 1)
                    Text(resultMessage).font(.footnote).foregroundColor(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 11))
            }

            if sendingID != nil {
                HStack(spacing: 11) {
                    ProgressView().tint(.white)
                    Text("正在发起设备接力…").font(.subheadline).foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if scanning && manager.devices.isEmpty {
                HStack(spacing: 11) {
                    ProgressView().tint(.white)
                    Text("正在搜索局域网接力设备…").font(.subheadline).foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            } else if manager.devices.isEmpty && resultMessage == nil {
                Text("没有发现接力设备。请在目标设备开启接力播放，并确保处于同一 Wi-Fi 网络。")
                    .font(.subheadline).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !manager.devices.isEmpty {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(manager.devices) { device in
                            deviceRow(device)
                            if device.id != manager.devices.last?.id {
                                Divider().overlay(Color.white.opacity(0.07))
                            }
                        }
                    }
                }
                .frame(maxHeight: 245)
            }

            HStack(spacing: 12) {
                Button { search() } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "arrow.clockwise")
                        Text("重新搜索")
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(sendingID != nil || scanning)

                Button { onDismiss() } label: {
                    Text("关闭").font(.subheadline.weight(.semibold))
                        .frame(minWidth: 66).padding(.vertical, 11)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 2)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 23, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 23, style: .continuous)
            .stroke(Color.white.opacity(0.09), lineWidth: 1))
    }

    private func deviceRow(_ device: TVDevice) -> some View {
        Button {
            guard sendingID == nil, player.currentEpisode != nil else { return }
            sendingID = device.id
            sendTask = Task { @MainActor in await send(to: device) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: device.deviceType == "tablet" ? "ipad.landscape" : (device.deviceType == "phone" ? "iphone" : "tv"))
                    .font(.system(size: 18, weight: .medium))
                    .foregroundColor(.white.opacity(0.92))
                    .frame(width: 42, height: 42)
                    .background(Color.white.opacity(0.085), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text(device.displayName).font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.primary).lineLimit(1)
                    Text(device.detail.isEmpty ? (device.deviceType == "tablet" ? "附近的平板" : (device.deviceType == "phone" ? "附近的手机" : "附近的电视")) : device.detail)
                        .font(.caption).foregroundColor(.secondary).lineLimit(2)
                }
                Spacer(minLength: 6)
                if sendingID == device.id {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundColor(.secondary)
                }
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(sendingID != nil || player.currentEpisode == nil)
    }

    private func search() {
        guard sendingID == nil else { return }
        searchTask?.cancel()
        resultMessage = nil
        resultAccepted = false
        scanning = true
        manager.onDiagnostic = { level, code, message in
            model.recordDiagnostic(domain: .handoff, level: level, code: code, message: message)
        }
        model.recordDiagnostic(domain: .handoff, level: .info, code: "HANDOFF_UI_SEARCH", message: "search tapped")
        manager.startDiscovery()

        searchTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 7_000_000_000)
            guard !Task.isCancelled else { return }
            if manager.devices.isEmpty && scanning {
                scanning = false
                if manager.errorMessage?.contains("正在等待网络或本地网络权限") != true {
                    resultMessage = "暂时没有发现接力设备。请确认目标设备已开启接力播放，并检查是否连接同一个 Wi-Fi。"
                    resultAccepted = false
                }
            }
        }
    }

    @MainActor
    private func send(to device: TVDevice) async {
        guard let seriesID = player.currentSeriesID, let episode = player.currentEpisode else {
            sendingID = nil
            resultAccepted = false
            resultMessage = "请先播放一集，再发起设备接力"
            return
        }

        searchTask?.cancel()
        scanning = false
        sendingID = device.id
        model.recordDiagnostic(domain: .handoff, level: .info, code: "HANDOFF_UI_SEND", message: "deviceID=\(device.deviceID) name=\(device.displayName) seriesID=\(seriesID) episode=\(episode.number) position=\(player.position)")
        resultMessage = nil
        defer { sendingID = nil }

        let targetEpisodeID = episode.id
        let clampedSeconds = clampedHandoffPosition(
            player.position,
            durationSeconds: player.duration
        )
        let positionMs = Int64((clampedSeconds * 1000.0).rounded(.towardZero))
        let shouldResumeOnFailure = player.isPlaying || player.playbackIsActivelyPlaying ||
            (!player.isUsingCustomMP4Engine &&
             player.avPlayer.timeControlStatus == .waitingToPlayAtSpecifiedRate)
        player.pausePlayback(source: "handoff")

        func resumeIfSameEpisode() {
            guard shouldResumeOnFailure,
                  player.currentSeriesID == seriesID,
                  player.currentEpisode?.id == targetEpisodeID else { return }
            player.resumePlayback(source: "handoff_rollback")
        }

        do {
            let result = try await manager.send(
                to: device,
                seriesID: seriesID,
                episode: episode.number,
                positionMs: positionMs,
                seriesTitle: player.currentTitle
            )
            resultAccepted = result.accepted
            resultMessage = result.message
            model.recordDiagnostic(domain: .handoff, level: result.accepted ? .info : .warn, code: "HANDOFF_UI_RESULT", message: "accepted=\(result.accepted) message=\(result.message)")
            if result.accepted {
                player.pausePlayback(source: "handoff")
                manager.stopDiscovery()
                autoDismissTask?.cancel()
                autoDismissTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    guard !Task.isCancelled else { return }
                    onDismiss()
                }
            } else {
                resumeIfSameEpisode()
            }
        } catch is CancellationError {
            // The remote outcome may be unknown; stay paused rather than risk dual playback.
            return
        } catch let handoffError as TVHandoffError {
            resultAccepted = false
            resultMessage = handoffError.localizedDescription
            if !handoffError.outcomeUnknown { resumeIfSameEpisode() }
        } catch {
            resultAccepted = false
            resultMessage = error.localizedDescription
            resumeIfSameEpisode()
        }
    }

    private func clampedHandoffPosition(_ raw: Double, durationSeconds: Double) -> Double {
        guard raw.isFinite, raw > 0 else { return 0 }
        let position = min(raw, 7 * 24 * 60 * 60)
        guard durationSeconds.isFinite, durationSeconds > 0 else { return position }
        if durationSeconds > 2, position >= durationSeconds - 1.5 {
            return max(0, durationSeconds - 2)
        }
        if durationSeconds <= 2, position >= durationSeconds {
            return max(0, durationSeconds - 0.1)
        }
        return position
    }

}
