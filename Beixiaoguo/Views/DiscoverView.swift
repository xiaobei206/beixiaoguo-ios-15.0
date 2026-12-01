import SwiftUI
import BeixiaoguoCore

struct DiscoverView: View {
    @EnvironmentObject private var model: AppModel
    private let columns = [
        GridItem(.flexible(), spacing: 13),
        GridItem(.flexible(), spacing: 13),
        GridItem(.flexible(), spacing: 13)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("贝小果").font(.largeTitle.bold())
                        Text("发现值得看的故事").font(.subheadline).foregroundColor(.secondary)
                    }
                    Spacer()
                    NavigationLink(destination: SearchView()) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 18, weight: .semibold))
                            .padding(12)
                            .background(Color.secondary.opacity(0.12), in: Circle())
                    }
                }
                .padding(.vertical, 5)

                if let error = model.lastError { InlineError(message: error) }

                if !model.recommendations.isEmpty {
                    LazyVGrid(columns: columns, spacing: 18) {
                        ForEach(model.recommendations, id: \.id) { item in
                            SeriesCard(
                                seriesID: item.id, title: item.title, coverURL: item.coverUrl,
                                subtitle: item.episodeCount > 0 ? "\(item.episodeCount) 集" : item.category
                            )
                        }
                    }
                } else if model.isLoadingHome {
                    ProgressView("正在加载推荐…").frame(maxWidth: .infinity).padding(.vertical, 60)
                } else {
                    EmptyState(title: "暂时没有推荐内容", detail: "下拉刷新，或检查网络连接")
                }

                if let hot = model.hotSearch, !hot.guesses.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("猜你想搜").font(.headline)
                            Spacer()
                            Image(systemName: "flame.fill").foregroundColor(.orange)
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                ForEach(Array(hot.guesses.prefix(12).enumerated()), id: \.offset) { _, item in
                                    NavigationLink(destination: SearchView(initialQuery: item.title)) {
                                        Text(item.title).font(.subheadline)
                                            .padding(.horizontal, 12).padding(.vertical, 8)
                                            .background(Color.secondary.opacity(0.1), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 15)
            .padding(.top, 8)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("推荐")
        .refreshable { await model.loadHome(force: true) }
        .task { await model.loadHome() }
    }
}
