import SwiftUI
import BeixiaoguoCore

struct NewReleasesView: View {
    @EnvironmentObject private var model: AppModel
    @State private var loading = false

    var body: some View {
        List {
            if let error = model.lastError { InlineError(message: error).listRowSeparator(.hidden) }
            if model.newReleases.isEmpty && !loading {
                EmptyState(title: "暂无新剧数据", detail: "稍后刷新试试")
                    .listRowSeparator(.hidden)
            }
            ForEach(Array(model.newReleases.enumerated()), id: \.offset) { _, item in
                NavigationLink(destination: SeriesDetailView(seriesID: item.seriesId)) {
                    CoverRow(
                        coverURL: item.coverUrl,
                        title: item.title,
                        subtitle: [item.note, item.episodeCount > 0 ? "\(item.episodeCount) 集" : "", item.heat]
                            .filter { !$0.isEmpty }.joined(separator: " · ")
                    )
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("新剧")
        .refreshable { await model.loadNewReleases() }
        .task {
            if model.newReleases.isEmpty {
                loading = true
                await model.loadNewReleases()
                loading = false
            }
        }
    }
}
