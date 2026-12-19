import SwiftUI
import BeixiaoguoCore

struct RankingView: View {
    @EnvironmentObject private var model: AppModel
    @State private var footerVisible = false
    @State private var scrollViewportHeight: CGFloat = 0
    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 12)]

    var body: some View {
        let rows = model.rankingItems.filter { !$0.seriesId.isEmpty }

        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                if !model.visibleRankContents.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(model.visibleRankContents, id: \.id) { content in
                                SelectChip(title: content.name, selected: content.id == model.rankContentID) {
                                    Task { await model.selectRankContent(content.id) }
                                }
                            }
                        }
                        .padding(.horizontal, 15)
                    }
                    if !model.visibleRankBoards.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(model.visibleRankBoards, id: \.id) { board in
                                    SelectChip(title: board.name, selected: board.id == model.rankBoardID) {
                                        Task { await model.selectRankBoard(board.id) }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 15)
                    }
                }

                if let error = model.rankingError {
                    InlineError(message: error).padding(.horizontal, 15)
                }

                if rows.isEmpty {
                    if model.isLoadingRanking {
                        ProgressView("正在加载排行榜…")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 56)
                    } else {
                        EmptyState(title: "排行榜暂时为空", detail: "可以稍后下拉刷新")
                            .padding(.horizontal, 15)
                        if model.rankingError != nil {
                            Button("重试") { Task { await model.loadRanking(force: true) } }
                                .font(.footnote)
                                .frame(maxWidth: .infinity)
                        }
                    }
                } else {
                    HStack {
                        Text("榜单内容").font(.headline)
                        Spacer()
                        Text("\(rows.count) 部").font(.caption).foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 15)

                    LazyVGrid(columns: columns, spacing: 18) {
                        ForEach(Array(rows.enumerated()), id: \.element.seriesId) { index, item in
                            SeriesCard(
                                seriesID: item.seriesId,
                                title: item.title,
                                coverURL: item.coverUrl,
                                subtitle: [item.episodeCount > 0 ? "\(item.episodeCount) 集" : "", item.score]
                                    .filter { !$0.isEmpty }.joined(separator: " · "),
                                badge: String(format: "%02d", item.position > 0 ? item.position : index + 1),
                                badgeColor: index < 3 ? .orange : Color.black.opacity(0.68)
                            )
                            .onAppear {
                                if shouldPrefetchMore(index: index, total: rows.count) {
                                    Task { await model.loadMoreRanking() }
                                }
                            }
                        }
                    }
                    .animation(nil, value: rows.count)
                    .padding(.horizontal, 15)

                    PaginationFooter(
                        isLoading: model.isLoadingRanking,
                        retryTitle: model.rankingError == nil ? nil : (model.rankingLoadFailed ? "加载失败，点击重试" : "刷新失败，点击重试"),
                        endTitle: model.rankingHasMore ? nil : "已经到底了",
                        onRetry: {
                            Task {
                                if model.rankingLoadFailed {
                                    await model.loadMoreRanking()
                                } else {
                                    await model.loadRanking(force: true)
                                }
                            }
                        }
                    )
                    .trackFooterVisibility(in: "rankingScroll", viewportHeight: scrollViewportHeight) { visible in
                        footerVisible = visible
                        if visible { triggerNextPageIfNeeded() }
                    }
                    .onAppear {
                        if footerVisible { triggerNextPageIfNeeded() }
                    }
                    .onDisappear { footerVisible = false }
                }
            }
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .coordinateSpace(name: "rankingScroll")
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { scrollViewportHeight = proxy.size.height }
                    .onChange(of: proxy.size.height) { scrollViewportHeight = $0 }
            }
        )
        .background(AmbientBackground())
        .navigationTitle("排行榜")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.loadRanking(force: true) }
        .onAppear { Task { await model.loadRanking() } }
        .onChange(of: model.isLoadingRanking) { isLoading in
            if !isLoading { triggerNextPageIfNeeded() }
        }
    }

    private func triggerNextPageIfNeeded() {
        guard !model.player.isPresented,
              footerVisible,
              model.rankingHasMore,
              !model.isLoadingRanking,
              model.rankingError == nil else { return }
        Task { await model.loadMoreRanking() }
    }

    private func shouldPrefetchMore(index: Int, total: Int) -> Bool {
        guard !model.player.isPresented,
              total > 0,
              model.rankingHasMore,
              !model.isLoadingRanking,
              model.rankingError == nil else {
            return false
        }
        return index == max(total - 4, 0)
    }
}

private struct SelectChip: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(selected ? .semibold : .medium))
                .foregroundColor(selected ? .white : .primary)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(selected ? Color(red: 0.20, green: 0.47, blue: 0.25) : Color.secondary.opacity(0.11), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
