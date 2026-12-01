import SwiftUI
import BeixiaoguoCore

struct RankingView: View {
    @EnvironmentObject private var model: AppModel
    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 12)]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 15) {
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
                            .padding(.horizontal, 15)
                        }
                    }
                }
                if let error = model.lastError { InlineError(message: error).padding(.horizontal, 15) }
                let rows = model.rankingItems.filter { !$0.seriesId.isEmpty }
                if rows.isEmpty && !model.isLoadingRanking {
                    EmptyState(title: "排行榜暂时为空", detail: "可以稍后下拉刷新").padding(.horizontal, 15)
                } else {
                    HStack {
                        Text("榜单内容").font(.headline)
                        Spacer()
                        Text("\(rows.count) 部").font(.caption).foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 15)
                    LazyVGrid(columns: columns, spacing: 18) {
                        ForEach(Array(rows.enumerated()), id: \.element.seriesId) { index, item in
                            NavigationLink(destination: SeriesDetailView(seriesID: item.seriesId)) {
                                VStack(alignment: .leading, spacing: 6) {
                                    ZStack(alignment: .topLeading) {
                                        CoverImage(url: item.coverUrl).aspectRatio(0.72, contentMode: .fill)
                                            .frame(maxWidth: .infinity).clipped()
                                            .clipShape(RoundedRectangle(cornerRadius: 11))
                                        Text(String(format: "%02d", item.position > 0 ? item.position : index + 1))
                                            .font(.system(size: 13, weight: .bold, design: .rounded)).foregroundColor(.white)
                                            .padding(.horizontal, 8).padding(.vertical, 5)
                                            .background(index < 3 ? Color.orange : Color.black.opacity(0.68), in: Capsule()).padding(7)
                                    }
                                    Text(item.title).font(.system(size: 14, weight: .semibold))
                                        .foregroundColor(.primary).lineLimit(2)
                                    Text([item.score, item.episodeCount > 0 ? "\(item.episodeCount) 集" : ""]
                                        .filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.caption).foregroundColor(.secondary).lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)
                            .onAppear {
                                if index >= rows.count - 6 { Task { await model.loadMoreRanking() } }
                            }
                        }
                    }
                    .padding(.horizontal, 15)
                }
                if model.isLoadingRanking {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 18)
                } else if !model.rankingHasMore && !model.rankingItems.isEmpty {
                    Text("已经到底了").font(.caption).foregroundColor(.secondary)
                        .frame(maxWidth: .infinity).padding(.vertical, 14)
                }
            }
            .padding(.top, 12).padding(.bottom, 24)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("排行榜").navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.loadRanking(force: true) }
        .task { if model.rankingItems.isEmpty { await model.loadRanking() } }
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
