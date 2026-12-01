import SwiftUI
import BeixiaoguoCore

struct RankingView: View {
    @EnvironmentObject private var model: AppModel
    @State private var loading = false

    var body: some View {
        List {
            if let error = model.lastError { InlineError(message: error).listRowSeparator(.hidden) }
            if model.rankingItems.isEmpty && !loading {
                EmptyState(title: "排行榜暂时为空", detail: "可以稍后下拉刷新")
                    .listRowSeparator(.hidden)
            }
            ForEach(Array(model.rankingItems.enumerated()), id: \.offset) { index, item in
                NavigationLink(destination: SeriesDetailView(seriesID: item.seriesId)) {
                    HStack(spacing: 12) {
                        Text(String(format: "%02d", item.rank > 0 ? item.rank : index + 1))
                            .font(.system(size: 18, weight: .bold, design: .rounded))
                            .foregroundColor(index < 3 ? .orange : .secondary)
                            .frame(width: 34)
                        CoverRow(
                            coverURL: item.coverUrl, title: item.title,
                            subtitle: [item.score, item.episodeCount > 0 ? "\(item.episodeCount) 集" : ""]
                                .filter { !$0.isEmpty }.joined(separator: " · ")
                        )
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("排行榜")
        .refreshable { await model.loadRanking() }
        .task {
            if model.rankingItems.isEmpty {
                loading = true
                await model.loadRanking()
                loading = false
            }
        }
    }
}
