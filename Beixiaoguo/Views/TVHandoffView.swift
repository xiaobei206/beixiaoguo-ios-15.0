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
            VStack(spacing: 0) {
                VStack(spacing: 7) {
                    Image(systemName: "airplayvideo").font(.system(size: 32)).foregroundColor(.green)
                    Text("投屏到电视").font(.title3.bold())
                    Text("只交接剧集、集数和播放进度，视频由电视自行加载")
                        .font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center)
                }
                .padding(.horizontal, 22).padding(.vertical, 18)

                if let resultMessage {
                    HStack(spacing: 9) {
                        Image(systemName: resultAccepted ? "checkmark.circle.fill" : "info.circle.fill")
                            .foregroundColor(resultAccepted ? .green : .orange)
                        Text(resultMessage).font(.footnote)
                        Spacer()
                    }
                    .padding(12).background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal, 15).padding(.bottom, 10)
                }

                if let error = manager.errorMessage {
                    InlineError(message: error).padding(.horizontal, 15).padding(.bottom, 10)
                }

                HStack {
                    Text("局域网电视").font(.headline)
                    Spacer()
                    Button { manager.startDiscovery() } label: {
                        Label(manager.isSearching ? "正在搜索" : "重新搜索", systemImage: "arrow.clockwise")
                            .font(.caption.weight(.medium))
                    }
                    .disabled(manager.isSearching)
                }
                .padding(.horizontal, 15).padding(.vertical, 10)

                if manager.devices.isEmpty {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text(manager.isSearching ? "正在查找运行 hongguoTV 的设备…" : "没有发现电视")
                            .font(.subheadline).foregroundColor(.secondary)
                        Text("请确认手机和电视处于同一局域网，并且电视端正在运行 hongguoTV。")
                            .font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity).padding(25)
                } else {
                    List(manager.devices) { device in
                        Button { Task { await send(to: device) } } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "tv").font(.title2).foregroundColor(.green)
                                    .frame(width: 38, height: 38)
                                    .background(Color.green.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(device.displayName).font(.subheadline.weight(.semibold)).foregroundColor(.primary)
                                    Text(device.detail).font(.caption).foregroundColor(.secondary)
                                }
                                Spacer()
                                if sendingID == device.id { ProgressView() }
                                else { Image(systemName: "chevron.right").font(.caption).foregroundColor(.secondary) }
                            }
                            .padding(.vertical, 5)
                        }
                        .disabled(sendingID != nil || player.currentEpisode == nil)
                    }
                    .listStyle(.plain)
                }
            }
            .navigationBarTitle("设备选择", displayMode: .inline)
            .navigationBarItems(leading: Button("关闭") { presentationMode.wrappedValue.dismiss() })
            .onAppear { manager.startDiscovery() }
            .onDisappear { manager.stopDiscovery() }
        }
        .navigationViewStyle(StackNavigationViewStyle())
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
