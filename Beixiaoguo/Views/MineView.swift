import SwiftUI
import BeixiaoguoCore

struct MineView: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 17)
                            .fill(LinearGradient(colors: [Color.green.opacity(0.85), Color.green.opacity(0.25)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                        Image(systemName: "leaf.fill").font(.system(size: 28, weight: .semibold)).foregroundColor(.white)
                    }
                    .frame(width: 58, height: 58)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("贝小果").font(.title3.bold())
                        Text("匿名使用 · 无需登录").font(.caption).foregroundColor(.secondary)
                    }
                }
                .padding(.vertical, 8)
            }
            Section("我的收藏") {
                if model.favorites.isEmpty { Text("还没有收藏的剧集").foregroundColor(.secondary) }
                else {
                    ForEach(model.favorites) { item in
                        NavigationLink(destination: SeriesDetailView(seriesID: item.seriesID)) {
                            CoverRow(coverURL: item.coverURL, title: item.title, subtitle: item.subtitle)
                        }
                        .swipeActions {
                            Button(role: .destructive) { model.toggleFavorite(item) } label: {
                                Label("取消收藏", systemImage: "star.slash")
                            }
                        }
                    }
                }
            }
            Section("观看历史") {
                if model.history.isEmpty { Text("播放过的内容会显示在这里").foregroundColor(.secondary) }
                else {
                    ForEach(model.history) { item in
                        NavigationLink(destination: SeriesDetailView(seriesID: item.seriesID)) {
                            CoverRow(coverURL: item.coverURL, title: item.title,
                                     subtitle: "第\(item.episodeNumber)集 · \(Self.position(item.position))")
                        }
                        .swipeActions {
                            Button(role: .destructive) { model.removeHistory(item.seriesID) } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                    Button("清空观看记录", role: .destructive) { model.clearHistory() }
                }
            }
            Section("实验室与设置") {
                NavigationLink(destination: PlaybackLabView()) { Label("播放实验室", systemImage: "waveform.path.ecg") }
                NavigationLink(destination: SettingsView()) { Label("设置与诊断", systemImage: "gearshape") }
                NavigationLink(destination: AboutView()) { Label("关于贝小果", systemImage: "sparkles") }
                HStack {
                    Text("版本")
                    Spacer()
                    Text("\(Self.version) · iOS 15.0+").foregroundColor(.secondary)
                }
            }
        }
        .listStyle(.insetGrouped).navigationTitle("我的")
    }

    private static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "未知"
    }

    private static func position(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "进度未知" }
        let value = max(0, Int(seconds))
        return String(format: "%02d:%02d", value / 60, value % 60)
    }
}
