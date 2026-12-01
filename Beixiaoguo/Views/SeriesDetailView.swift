import SwiftUI
import BeixiaoguoCore

struct SeriesDetailView: View {
    @EnvironmentObject private var model: AppModel
    let seriesID: String
    @State private var series: Series?
    @State private var episodes: [Episode] = []
    @State private var album: Album?
    @State private var loading = true
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            if let series {
                VStack(alignment: .leading, spacing: 18) {
                    AsyncImage(url: URL(string: series.coverUrl)) { phase in
                        if case .success(let image) = phase {
                            image.resizable().scaledToFill()
                        } else {
                            RoundedRectangle(cornerRadius: 14).fill(Color.secondary.opacity(0.15))
                                .overlay(Image(systemName: "play.rectangle.fill").font(.largeTitle).foregroundColor(.secondary))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 245)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 14))

                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(series.title).font(.title2.bold())
                            Text([series.rightText, series.author, series.category].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption).foregroundColor(.secondary)
                        }
                        Spacer()
                        Button {
                            model.toggleFavorite(LibraryItem(
                                seriesID: series.id, title: series.title,
                                coverURL: series.coverUrl, subtitle: series.rightText
                            ))
                        } label: {
                            Image(systemName: model.isFavorite(series.id) ? "star.fill" : "star")
                                .font(.title3).padding(10)
                                .background(Color.secondary.opacity(0.12), in: Circle())
                        }
                        .accessibilityLabel(model.isFavorite(series.id) ? "取消收藏" : "收藏")
                    }

                    if !series.description.isEmpty {
                        Text(series.description).font(.body).foregroundColor(.secondary)
                    }

                    if let album, !album.seasons.isEmpty {
                        VStack(alignment: .leading, spacing: 9) {
                            Text("季").font(.headline)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack {
                                    ForEach(album.seasons, id: \.seriesId) { season in
                                        NavigationLink(destination: SeriesDetailView(seriesID: season.seriesId)) {
                                            Text(season.title.isEmpty ? "第\(season.index)季" : season.title)
                                                .font(.subheadline.weight(.medium))
                                                .padding(.horizontal, 13).padding(.vertical, 9)
                                                .background(Color.secondary.opacity(0.12), in: Capsule())
                                        }
                                    }
                                }
                            }
                        }
                    }

                    HStack {
                        Text("分集").font(.headline)
                        Spacer()
                        Text("\(episodes.count) 集").font(.caption).foregroundColor(.secondary)
                    }

                    if episodes.isEmpty {
                        EmptyState(title: "暂无分集", detail: "服务端可能尚未公开分集")
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 9)], spacing: 9) {
                            ForEach(Array(episodes.enumerated()), id: \.element.id) { index, episode in
                                Button {
                                    let resume = model.history.first {
                                        $0.seriesID == series.id && $0.episodeID == episode.id
                                    }?.position ?? 0
                                    Task {
                                        await model.player.play(
                                            series: series, episodes: episodes,
                                            at: index, resumeAt: resume
                                        )
                                    }
                                } label: {
                                    VStack(spacing: 4) {
                                        Text("\(episode.number)")
                                            .font(.system(size: 16, weight: .semibold, design: .rounded))
                                        Text(episode.isNew ? "更新" : (episode.playable ? "播放" : "不可播"))
                                            .font(.caption2)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .background(Color.secondary.opacity(episode.playable ? 0.10 : 0.05),
                                                in: RoundedRectangle(cornerRadius: 10))
                                }
                                .disabled(!episode.playable)
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(16)
            } else if loading {
                ProgressView("正在加载详情…").frame(maxWidth: .infinity).padding(.top, 80)
            } else {
                EmptyState(title: "详情加载失败", detail: errorMessage ?? "请返回后重试")
                    .padding(.horizontal)
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(series?.title ?? "剧集详情")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: seriesID) { await loadDetail() }
        .refreshable { await loadDetail() }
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
            if loadedSeries.isMultiSeason {
                album = try? await model.fetchSeasons(seriesID)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
