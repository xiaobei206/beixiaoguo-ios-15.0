import SwiftUI
import BeixiaoguoCore

struct DiscoverView: View {
    @EnvironmentObject private var model: AppModel
    @State private var footerVisible = false
    @State private var scrollViewportHeight: CGFloat = 0
    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("贝小果").font(.largeTitle.bold())
                        Text("发现值得看的故事").font(.subheadline).foregroundColor(.secondary)
                    }
                    Spacer()
                    NavigationLink(destination: SearchView()) {
                        Image(systemName: "magnifyingglass").font(.system(size: 18, weight: .semibold))
                            .padding(12).background(Color.secondary.opacity(0.12), in: Circle())
                    }
                }
                .padding(.top, 8)

                if let error = model.homeError {
                    InlineError(message: error)
                }

                if !model.recommendations.isEmpty {
                    HStack {
                        Text("为你推荐").font(.headline)
                        Spacer()
                        Text("\(model.recommendations.count) 部").font(.caption).foregroundColor(.secondary)
                    }

                    LazyVGrid(columns: columns, spacing: 18) {
                        ForEach(Array(model.recommendations.enumerated()), id: \.element.id) { index, item in
                            SeriesCard(
                                seriesID: item.id,
                                title: item.title,
                                coverURL: item.coverUrl,
                                subtitle: item.episodeCount > 0 ? "\(item.episodeCount) 集" : item.category
                            )
                            .onAppear {
                                if shouldPrefetchMore(index: index, total: model.recommendations.count) {
                                    Task { await model.loadMoreHome() }
                                }
                            }
                        }
                    }
                    .animation(nil, value: model.recommendations.count)

                    PaginationFooter(
                        isLoading: model.isLoadingHome,
                        retryTitle: model.homeError == nil ? nil : (model.homeLoadFailed ? "加载失败，点击重试" : "刷新失败，点击重试"),
                        endTitle: model.recommendationHasMore ? nil : "已经看到全部推荐",
                        onRetry: {
                            Task {
                                if model.homeLoadFailed {
                                    await model.loadMoreHome()
                                } else {
                                    await model.loadHome(force: true)
                                }
                            }
                        }
                    )
                    .trackFooterVisibility(in: "discoverScroll", viewportHeight: scrollViewportHeight) { visible in
                        footerVisible = visible
                        if visible { triggerNextPageIfNeeded() }
                    }
                    .onAppear {
                        if footerVisible { triggerNextPageIfNeeded() }
                    }
                    .onDisappear { footerVisible = false }
                } else if model.isLoadingHome {
                    ProgressView("正在加载推荐…")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 56)
                } else {
                    EmptyState(title: "暂时没有推荐内容", detail: "下拉刷新，或检查网络连接")
                    if model.homeError != nil {
                        Button("重新加载") { Task { await model.loadHome(force: true) } }
                            .font(.footnote)
                            .frame(maxWidth: .infinity)
                    }
                }

                if let hot = model.hotSearch, !hot.guesses.isEmpty {
                    VStack(alignment: .leading, spacing: 11) {
                        HStack {
                            Text("猜你想搜").font(.headline)
                            Spacer()
                            Image(systemName: "flame.fill").foregroundColor(.orange)
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(Array(hot.guesses.prefix(16).enumerated()), id: \.offset) { _, item in
                                    NavigationLink(destination: SearchView(initialQuery: item.title)) {
                                        Text(item.title).font(.subheadline).lineLimit(1)
                                            .padding(.horizontal, 13).padding(.vertical, 8)
                                            .background(Color.secondary.opacity(0.10), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 15)
            .padding(.bottom, 24)
        }
        .coordinateSpace(name: "discoverScroll")
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { scrollViewportHeight = proxy.size.height }
                    .onChange(of: proxy.size.height) { scrollViewportHeight = $0 }
            }
        )
        .background(AmbientBackground())
        .navigationTitle("推荐")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.loadHome(force: true) }
        .onAppear { Task { await model.loadHome() } }
        .onChange(of: model.isLoadingHome) { isLoading in
            if !isLoading { triggerNextPageIfNeeded() }
        }
    }

    private func triggerNextPageIfNeeded() {
        guard !model.player.isPresented,
              footerVisible,
              model.recommendationHasMore,
              !model.isLoadingHome,
              model.homeError == nil else { return }
        Task { await model.loadMoreHome() }
    }

    private func shouldPrefetchMore(index: Int, total: Int) -> Bool {
        guard !model.player.isPresented,
              total > 0,
              model.recommendationHasMore,
              !model.isLoadingHome,
              model.homeError == nil else {
            return false
        }
        return index == max(total - 4, 0)
    }
}
