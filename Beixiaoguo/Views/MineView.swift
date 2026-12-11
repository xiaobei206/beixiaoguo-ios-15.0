import SwiftUI
import UIKit
import BeixiaoguoCore

struct MineView: View {
    @EnvironmentObject private var model: AppModel
    @State private var confirmClearHistory = false
    @State private var containerWidth: CGFloat = 390

    /// Three poster tiles fit across the available container width; the rest remain
    /// in the same horizontal shelf and can be reached with a left swipe.
    private var posterCardWidth: CGFloat {
        min(116, max(76, (containerWidth - 84) / 3))
    }

    private var posterShelfHeight: CGFloat {
        posterCardWidth * 1.42 + 60
    }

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

            Section {
                if model.favorites.isEmpty {
                    Text("还没有收藏的剧集")
                        .foregroundColor(.secondary)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 10) {
                            ForEach(model.favorites) { item in
                                NavigationLink(destination: SeriesDetailView(seriesID: item.seriesID)) {
                                    MinePosterCard(
                                        coverURL: item.coverURL,
                                        title: item.title,
                                        subtitle: item.subtitle,
                                        width: posterCardWidth
                                    )
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button(role: .destructive) {
                                        model.toggleFavorite(item)
                                    } label: {
                                        Label("取消收藏", systemImage: "star.slash")
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 3)
                    }
                    .frame(height: posterShelfHeight)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    .listRowBackground(Color.clear)
                }
            } header: {
                shelfHeader("我的收藏", count: model.favorites.count)
            }

            Section {
                if model.followUps.isEmpty {
                    Text("还没有追更预约")
                        .foregroundColor(.secondary)
                } else {
                    ForEach(model.followUps) { item in
                        HStack(spacing: 10) {
                            NavigationLink(destination: SeriesDetailView(seriesID: item.seriesID)) {
                                HStack(spacing: 11) {
                                    CoverImage(url: item.coverURL)
                                        .frame(width: 48, height: 66)
                                        .clipped()
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(item.title)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundColor(.primary)
                                            .lineLimit(2)
                                        let seasonText = item.seasons.count > 1
                                            ? "已知 \(item.seasons.count) 季 · 持续追更"
                                            : (item.seasons.first.map { "第 \($0.number) 季 · \($0.episodeCount) 集" } ?? "持续追踪后续上新")
                                        Text(seasonText)
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(.secondary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Button {
                                model.removeFollowUp(seriesID: item.seriesID)
                            } label: {
                                Image(systemName: "bell.slash")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundColor(.red.opacity(0.85))
                                    .frame(width: 34, height: 42)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("取消\(item.title)追更预约")
                        }
                        .padding(.vertical, 3)
                    }
                }
            } header: {
                shelfHeader("追更预约", count: model.followUps.count)
            }

            Section {
                if model.history.isEmpty {
                    Text("播放过的内容会显示在这里")
                        .foregroundColor(.secondary)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 10) {
                            ForEach(model.history) { item in
                                NavigationLink(destination: SeriesDetailView(
                                    seriesID: item.seriesID,
                                    historyRecord: item
                                )) {
                                    MinePosterCard(
                                        coverURL: item.coverURL,
                                        title: item.title,
                                        subtitle: "第\(item.episodeNumber)集 · \(Self.position(item.position))",
                                        width: posterCardWidth
                                    )
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("查看\(item.title)详情，上次播放第\(item.episodeNumber)集，\(Self.position(item.position))")
                                .contextMenu {
                                    Button(role: .destructive) {
                                        model.removeHistory(item.seriesID)
                                    } label: {
                                        Label("删除观看记录", systemImage: "trash")
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 3)
                    }
                    .frame(height: posterShelfHeight)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    .listRowBackground(Color.clear)

                    Button("清空观看记录", role: .destructive) {
                        confirmClearHistory = true
                    }
                }
            } header: {
                shelfHeader("观看历史", count: model.history.count)
            }

            Section("实验室与设置") {
                NavigationLink(destination: PlaybackLabView(player: model.player, playbackLab: model.playbackLab)) { Label("播放实验室", systemImage: "waveform.path.ecg") }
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
        .background(GeometryReader { geometry in
            Color.clear
                .onAppear { containerWidth = geometry.size.width }
                .onChange(of: geometry.size.width) { containerWidth = $0 }
        })
        .confirmationDialog(
            "清空所有观看记录？",
            isPresented: $confirmClearHistory,
            titleVisibility: .visible
        ) {
            Button("清空观看记录", role: .destructive) { model.clearHistory() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("此操作会删除本机的全部观看历史，不会删除收藏。")
        }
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

    @ViewBuilder
    private func shelfHeader(_ title: String, count: Int) -> some View {
        HStack(spacing: 5) {
            Text(title)
            Spacer()
            if count > 3 {
                Image(systemName: "arrow.left")
                    .font(.system(size: 10, weight: .medium))
                Text("向左滑动")
                    .font(.caption2)
            }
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

private struct MinePosterCard: View {
    let coverURL: String
    let title: String
    let subtitle: String
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            CoverImage(url: coverURL)
                .frame(width: width, height: width * 1.42)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.primary.opacity(0.08), lineWidth: 0.6)
                )
                .shadow(color: Color.black.opacity(0.08), radius: 5, y: 2)

            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.primary)
                .lineLimit(2)
                .frame(width: width, height: 30, alignment: .topLeading)

            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 10, weight: .regular))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .frame(width: width, alignment: .leading)
            }
        }
        .frame(width: width, alignment: .topLeading)
        .contentShape(Rectangle())
    }
}
