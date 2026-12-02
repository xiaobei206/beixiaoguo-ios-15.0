import SwiftUI
import BeixiaoguoCore

struct MineView: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    Image("BeixiaoguoBrand")
                        .resizable()
                        .scaledToFill()
                        .frame(width: 58, height: 58)
                        .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 17, style: .continuous)
                                .stroke(Color.white.opacity(0.16), lineWidth: 0.5)
                        )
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
                        Button {
                            Task { await model.resumeHistory(item) }
                        } label: {
                            HStack(spacing: 8) {
                                CoverRow(coverURL: item.coverURL, title: item.title,
                                         subtitle: "继续：第\(item.episodeNumber)集 · \(Self.position(item.position))")
                                if model.resumingHistoryID == item.seriesID {
                                    ProgressView().padding(.trailing, 6)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(model.resumingHistoryID != nil)
                        .accessibilityLabel("继续播放\(item.title)，第\(item.episodeNumber)集，\(Self.position(item.position))")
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
        .listStyle(.insetGrouped)
        .background(AmbientBackground())
        .navigationTitle("我的")
        .alert(isPresented: Binding(
            get: { model.historyResumeError != nil },
            set: { if !$0 { model.clearHistoryResumeError() } }
        )) {
            Alert(
                title: Text("无法恢复播放"),
                message: Text(model.historyResumeError ?? "请稍后重试"),
                dismissButton: .default(Text("好")) { model.clearHistoryResumeError() }
            )
        }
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
