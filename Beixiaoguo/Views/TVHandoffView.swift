import SwiftUI
import BeixiaoguoCore

struct TVHandoffView: View {
    @EnvironmentObject private var player: PlayerManager
    @Environment(\.presentationMode) private var presentationMode
    @StateObject private var manager = TVHandoffManager()
    @State private var sendingID: String?
    @State private var resultMessage: String?
    @State private var resultAccepted = false

    var body: some View {
        NavigationView {
            ZStack {
                Color(uiColor: .systemBackground).ignoresSafeArea()
                VStack(spacing: 0) {
                    header
                    if let resultMessage {
                        HStack(spacing: 9) {
                            Image(systemName: resultAccepted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                                .foregroundColor(resultAccepted ? .green : .orange)
                            Text(resultMessage).font(.footnote).foregroundColor(.primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(12)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                        .padding(.bottom, 10)
                    }

                    if let error = manager.errorMessage {
                        InlineError(message: error).padding(.bottom, 10)
                    }

                    if manager.devices.isEmpty {
                        emptyState
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 10) {
                                ForEach(manager.devices) { device in
                                    deviceRow(device)
                                }
                            }
                            .padding(.vertical, 8)
                        }
                    }
                }
                .padding(.horizontal, 18)
            }
            .navigationBarHidden(true)
            .onAppear { manager.startDiscovery() }
            .onDisappear { manager.stopDiscovery() }
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button { presentationMode.wrappedValue.dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white.opacity(0.82))
                    .frame(width: 36, height: 36)
                    .background(Color.white.opacity(0.08), in: Circle())
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("投屏").font(.title2.bold()).foregroundColor(.primary)
                Text("附近设备").font(.caption).foregroundColor(.secondary)
            }
            Spacer()
            Button { manager.startDiscovery() } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white.opacity(0.88))
                    .frame(width: 38, height: 38)
                    .background(Color.white.opacity(0.08), in: Circle())
            }
            .disabled(manager.isSearching || sendingID != nil)
        }
        .padding(.top, 10)
        .padding(.bottom, 18)
    }

    private var emptyState: some View {
        VStack(spacing: 13) {
            Spacer()
            Image(systemName: manager.isSearching ? "dot.radiowaves.left.and.right" : "tv")
                .font(.system(size: 40, weight: .light))
                .foregroundColor(.white.opacity(0.56))
                .frame(width: 90, height: 90)
                .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 25, style: .continuous))
            Text(manager.isSearching ? "正在搜索附近设备" : "未发现设备")
                .font(.headline)
            if manager.isSearching {
                ProgressView().tint(.white.opacity(0.8)).padding(.top, 2)
            } else {
                Button("重新搜索") { manager.startDiscovery() }
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(Color.white.opacity(0.09), in: Capsule())
                    .padding(.top, 2)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func deviceRow(_ device: TVDevice) -> some View {
        Button { Task { await send(to: device) } } label: {
            HStack(spacing: 13) {
                Image(systemName: "tv")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundColor(.white.opacity(0.92))
                    .frame(width: 46, height: 46)
                    .background(Color.white.opacity(0.085), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text(device.displayName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    Text(device.detail)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if sendingID == device.id {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.secondary)
                }
            }
            .padding(12)
            .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .stroke(Color.white.opacity(0.055), lineWidth: 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(sendingID != nil || player.currentEpisode == nil)
    }

    @MainActor
    private func send(to device: TVDevice) async {
        guard let seriesID = player.currentSeriesID, let episode = player.currentEpisode else {
            resultAccepted = false
            resultMessage = "当前没有正在播放的剧集"
            return
        }
        sendingID = device.id
        resultMessage = nil
        defer { sendingID = nil }
        do {
            let result = try await manager.send(
                to: device, seriesID: seriesID, episode: episode.number,
                positionMs: Int64(max(0, player.position) * 1000)
            )
            resultAccepted = result.accepted
            resultMessage = result.message
            if result.accepted { manager.stopDiscovery() }
        } catch {
            resultAccepted = false
            resultMessage = error.localizedDescription
        }
    }
}
