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
    private let episodeColumns = [GridItem(.adaptive(minimum: 58), spacing: 9)]

    var body: some View {
        ScrollView {
            if let series {
                VStack(alignment: .leading, spacing: 17) {
                    HStack(spacing: 15) {
                        CoverImage(url: series.coverUrl).frame(width: 118, height: 158).clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 8) {
                            Text(series.title).font(.title3.bold()).lineLimit(3)
                            Text(series.rightText.isEmpty ? "\(series.episodeCount) 集" : series.rightText)
                                .font(.subheadline).foregroundColor(.secondary)
                            if !series.category.isEmpty { Text(series.category).font(.caption).foregroundColor(.secondary) }
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 6)

                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(series.title).font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
                            Text([series.rightText, series.author, series.category].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption).foregroundColor(.secondary)
                        }
                        Spacer(minLength: 4)
                        Button {
                            model.toggleFavorite(LibraryItem(seriesID: series.id, title: series.title,
                                                              coverURL: series.coverUrl, subtitle: series.rightText))
                        } label: {
                            Image(systemName: model.isFavorite(series.id) ? "star.fill" : "star")
                                .font(.title3).foregroundColor(model.isFavorite(series.id) ? .orange : .primary)
                                .padding(11).background(Color.secondary.opacity(0.12), in: Circle())
                        }
                    }

                    if !series.description.isEmpty {
                        Text(series.description).font(.subheadline).lineSpacing(4).foregroundColor(.secondary).lineLimit(5)
                    }

                    if let album, !album.seasons.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("剧集系列").font(.headline)
                                Spacer()
                                Text("\(album.seasons.count) 季").font(.caption).foregroundColor(.secondary)
                            }
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 9) {
                                    ForEach(album.seasons.sorted(by: { $0.index < $1.index }), id: \.seriesId) { season in
                                        if season.seriesId == seriesID {
                                            Text("第\(season.index)季").font(.subheadline.weight(.semibold)).foregroundColor(.white)
                                                .padding(.horizontal, 16).padding(.vertical, 9)
                                                .background(Color(red: 0.20, green: 0.47, blue: 0.25), in: Capsule())
                                        } else {
                                            NavigationLink(destination: SeriesDetailView(seriesID: season.seriesId)) {
                                                Text("第\(season.index)季").font(.subheadline.weight(.medium)).foregroundColor(.primary)
                                                    .padding(.horizontal, 16).padding(.vertical, 9)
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
                        Text("\(episodes.count) 集").font(.caption).foregroundColor(.secondary)
                    }

                    if episodes.isEmpty {
                        EmptyState(title: "暂无分集", detail: "服务端可能尚未公开分集")
                    } else {
                        LazyVGrid(columns: episodeColumns, spacing: 9) {
                            ForEach(Array(episodes.enumerated()), id: \.element.id) { index, episode in
                                Button {
                                    let resume = model.history.first {
                                        $0.seriesID == series.id && $0.episodeID == episode.id
                                    }?.position ?? 0
                                    Task { await model.player.play(series: series, episodes: episodes, at: index, resumeAt: resume) }
                                } label: {
                                    ZStack(alignment: .topTrailing) {
                                        Text("\(episode.number)").font(.system(size: 16, weight: .semibold, design: .rounded))
                                            .foregroundColor(episode.playable ? .primary : .secondary)
                                            .frame(maxWidth: .infinity, minHeight: 45)
                                            .background(Color.secondary.opacity(episode.playable ? 0.10 : 0.045),
                                                        in: RoundedRectangle(cornerRadius: 9))
                                        if episode.isNew { Circle().fill(Color.green).frame(width: 6, height: 6).padding(6) }
                                    }
                                }
                                .buttonStyle(.plain)
                                .disabled(!episode.playable)
                            }
                        }
                    }
                }
                .padding(.horizontal, 15).padding(.top, 8).padding(.bottom, 28)
            } else if loading {
                ProgressView("正在加载详情…").frame(maxWidth: .infinity).padding(.top, 90)
            } else {
                EmptyState(title: "详情加载失败", detail: errorMessage ?? "请返回后重试").padding(.horizontal, 15)
            }
        }
        .background {
            if let series {
                SeriesBackdrop(url: series.coverUrl)
            } else {
                AmbientBackground()
            }
        }
        .navigationTitle(series?.title ?? "剧集详情").navigationBarTitleDisplayMode(.inline)
        .task(id: seriesID) { await loadDetail() }
        .refreshable { await loadDetail() }
    }

    @MainActor
    private func loadDetail() async {
        loading = true; errorMessage = nil
        defer { loading = false }
        do {
            async let seriesRequest = model.fetchSeries(seriesID)
            async let episodeRequest = model.fetchEpisodes(seriesID)
            let (loadedSeries, loadedEpisodes) = try await (seriesRequest, episodeRequest)
            series = loadedSeries
            episodes = loadedEpisodes
            if loadedSeries.isMultiSeason || !loadedSeries.relatedAlbumId.isEmpty {
                album = try? await model.fetchSeasons(seriesID)
            } else { album = nil }
        } catch { errorMessage = error.localizedDescription }
    }
}
