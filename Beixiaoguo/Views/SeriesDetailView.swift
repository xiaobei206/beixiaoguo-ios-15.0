import SwiftUI
import BeixiaoguoCore

struct SeriesDetailView: View {
    @EnvironmentObject private var model: AppModel
    let seriesID: String
    var historyRecord: WatchRecord? = nil

    @State private var series: Series?
    @State private var episodes: [Episode] = []
    @State private var album: Album?
    @State private var loading = true
    @State private var errorMessage: String?
    @State private var isLaunchingPlayback = false
    @State private var showFollowUpLimitAlert = false
    private let episodeColumns = [GridItem(.adaptive(minimum: 62), spacing: 9)]

    private var savedRecord: WatchRecord? {
        model.history.first(where: { $0.seriesID == seriesID })
            ?? (historyRecord?.seriesID == seriesID ? historyRecord : nil)
    }

    private var savedEpisodeIndex: Int? {
        guard let record = savedRecord else { return nil }
        return episodes.firstIndex(where: { $0.id == record.episodeID })
            ?? episodes.firstIndex(where: { $0.number == record.episodeNumber })
    }

    var body: some View {
        ScrollView {
            if let series {
                VStack(alignment: .leading, spacing: 19) {
                    hero(series)

                    if !series.description.isEmpty {
                        Text(series.description)
                            .font(.subheadline)
                            .lineSpacing(4)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let record = savedRecord {
                        if let index = savedEpisodeIndex {
                            Button {
                                playEpisode(at: index, resumeAt: record.position)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 16, weight: .bold))
                                        .frame(width: 42, height: 42)
                                        .background(Color.white.opacity(0.18), in: Circle())
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("继续播放").font(.headline)
                                        Text("第\(episodes[index].number)集 · \(Self.position(record.position))")
                                            .font(.caption)
                                            .foregroundColor(.white.opacity(0.78))
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(.white.opacity(0.75))
                                }
                                .foregroundColor(.white)
                                .padding(13)
                                .background(
                                    LinearGradient(
                                        colors: [
                                            Color(red: 0.20, green: 0.47, blue: 0.25),
                                            Color(red: 0.13, green: 0.34, blue: 0.20)
                                        ],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    ),
                                    in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("继续播放第\(episodes[index].number)集，进度\(Self.position(record.position))")
                        } else {
                            Text("上次观看的第\(record.episodeNumber)集暂时不在当前分集列表中，请从下方重新选择")
                                .font(.footnote)
                                .foregroundColor(.secondary)
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                        }
                    }

                    if let album, !album.seasons.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("剧集系列").font(.headline)
                                Spacer()
                                Text("\(album.seasons.count) 季")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 9) {
                                    ForEach(album.seasons.sorted(by: { $0.index < $1.index }), id: \.seriesId) { season in
                                        if season.seriesId == seriesID {
                                            Text("第\(season.index)季")
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundColor(.white)
                                                .padding(.horizontal, 13)
                                                .padding(.vertical, 8)
                                                .background(Color(red: 0.20, green: 0.47, blue: 0.25), in: Capsule())
                                        } else {
                                            NavigationLink(destination: SeriesDetailView(seriesID: season.seriesId)) {
                                                Text("第\(season.index)季")
                                                    .font(.subheadline.weight(.medium))
                                                    .foregroundColor(.primary)
                                                    .padding(.horizontal, 13)
                                                    .padding(.vertical, 8)
                                                    .background(Color.secondary.opacity(0.11), in: Capsule())
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }
                        }
                    }

                    HStack {
                        Text("选集").font(.headline)
                        Spacer()
                        Text("\(episodes.count) 集")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    if episodes.isEmpty {
                        EmptyState(title: "暂无分集", detail: "服务端可能尚未公开分集")
                    } else {
                        LazyVGrid(columns: episodeColumns, spacing: 9) {
                            ForEach(Array(episodes.enumerated()), id: \.element.id) { index, episode in
                                let isLastWatched = index == savedEpisodeIndex
                                Button {
                                    let resume = isLastWatched ? (savedRecord?.position ?? 0) : 0
                                    playEpisode(at: index, resumeAt: resume)
                                } label: {
                                    VStack(spacing: 3) {
                                        Text("\(episode.number)")
                                            .font(.system(size: 16, weight: .semibold, design: .rounded))
                                            .foregroundColor(.primary)

                                        if isLastWatched {
                                            Text("上次观看")
                                                .font(.system(size: 10, weight: .medium))
                                                .foregroundColor(Color(red: 0.20, green: 0.53, blue: 0.29))
                                        }
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 49)
                                    .background(
                                        isLastWatched ? Color.green.opacity(0.12) : Color.secondary.opacity(0.08),
                                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .stroke(
                                                isLastWatched ? Color.green.opacity(0.28) : Color.primary.opacity(0.035),
                                                lineWidth: 0.8
                                            )
                                    )
                                    .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                }
                                .buttonStyle(.plain)
                                .disabled(!episode.playable)
                                .accessibilityLabel(isLastWatched ? "第\(episode.number)集，上次观看" : "第\(episode.number)集")
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 30)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if loading {
                ProgressView("正在加载详情…")
                    .frame(maxWidth: .infinity)
                    .padding(.top, 90)
            } else {
                EmptyState(title: "详情加载失败", detail: errorMessage ?? "请返回后重试")
                    .padding(.horizontal, 16)
                    .padding(.top, 60)
            }
        }
        .background {
            if let series {
                SeriesBackdrop(url: series.coverUrl)
            } else {
                AmbientBackground()
            }
        }
        .navigationTitle(series?.title ?? "剧集详情")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: seriesID) { await loadDetail() }
        .refreshable { await loadDetail() }
        .alert(isPresented: $showFollowUpLimitAlert) {
            Alert(
                title: Text("追更预约已满"),
                message: Text("本机最多保存 200 部短剧，请先取消一部再添加。"),
                dismissButton: .default(Text("知道了"))
            )
        }
    }

    private func hero(_ series: Series) -> some View {
        HStack(alignment: .bottom, spacing: 15) {
            CoverImage(url: series.coverUrl)
                .frame(width: 112, height: 154)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.primary.opacity(0.10), lineWidth: 0.5)
                )

            VStack(alignment: .leading, spacing: 5) {
                // Keep useful metadata above the bottom three rows.
                if !series.category.isEmpty {
                    Text(series.category)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                if !series.author.isEmpty {
                    Text(series.author)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                // The final three rows are title, full episode count, favorite.
                Text(series.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.primary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                Text("全\(series.episodeCount)集")
                    .font(.subheadline)
                    .foregroundColor(.secondary)

                HStack(spacing: 7) {
                    Button {
                        model.toggleFavorite(LibraryItem(
                            seriesID: series.id,
                            title: series.title,
                            coverURL: series.coverUrl,
                            subtitle: series.rightText
                        ))
                    } label: {
                        Label(
                            model.isFavorite(series.id) ? "已收藏" : "收藏",
                            systemImage: model.isFavorite(series.id) ? "star.fill" : "star"
                        )
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .foregroundColor(model.isFavorite(series.id) ? .orange : .primary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Color.secondary.opacity(0.10), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        if model.isFollowing(series.id) {
                            model.removeFollowUp(seriesID: series.id)
                        } else if !model.addFollowUp(for: series, album: album) {
                            showFollowUpLimitAlert = true
                        }
                    } label: {
                        Label(
                            model.isFollowing(series.id) ? "已预约" : "追更预约",
                            systemImage: model.isFollowing(series.id) ? "bell.fill" : "bell.badge"
                        )
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .foregroundColor(model.isFollowing(series.id) ? Color(red: 0.20, green: 0.53, blue: 0.29) : .primary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Color.secondary.opacity(0.10), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(model.isFollowing(series.id) ? "取消追更预约" : "追更预约")
                }
            }
            .frame(maxWidth: .infinity, minHeight: 154, alignment: .bottomLeading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func playEpisode(at index: Int, resumeAt: Double = 0) {
        guard !isLaunchingPlayback, let series, episodes.indices.contains(index) else { return }
        isLaunchingPlayback = true
        let safePosition = resumeAt.isFinite ? max(0, resumeAt) : 0
        Task { @MainActor in
            defer { isLaunchingPlayback = false }
            await model.player.play(
                series: series,
                episodes: episodes,
                at: index,
                resumeAt: safePosition,
                album: album
            )
        }
    }

    @MainActor
    private func loadDetail() async {
        loading = true
        errorMessage = nil
        defer { loading = false }
        do {
            async let seriesRequest = model.fetchSeries(seriesID)
            async let episodeRequest = model.fetchEpisodes(seriesID)
            let (loadedSeries, loadedEpisodes) = try await (seriesRequest, episodeRequest)
            series = loadedSeries
            episodes = loadedEpisodes
            if loadedSeries.isMultiSeason || !loadedSeries.relatedAlbumId.isEmpty {
                album = try? await model.fetchSeasons(seriesID)
            } else {
                album = nil
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private static func position(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "进度未知" }
        let value = max(0, Int(seconds))
        return String(format: "%02d:%02d", value / 60, value % 60)
    }
}
