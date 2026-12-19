import SwiftUI
import BeixiaoguoCore

struct NewReleasesView: View {
    @EnvironmentObject private var model: AppModel
    @State private var footerVisible = false
    @State private var scrollViewportHeight: CGFloat = 0
    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 12)]

    private static let keyFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyyMMdd"
        return formatter
    }()

    private static let labelFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "M/d"
        return formatter
    }()

    private static let weekdayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "EEE"
        return formatter
    }()

    var body: some View {
        let items = model.newReleases

        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                if !model.newDates.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(model.newDates, id: \.self) { date in
                                Button { Task { await model.selectNewDate(date) } } label: {
                                    VStack(spacing: 3) {
                                        Text(dateLabel(date))
                                            .font(.subheadline.weight(date == model.selectedNewDate ? .semibold : .medium))
                                        Text(dateSuffix(date))
                                            .font(.caption2)
                                            .opacity(0.8)
                                    }
                                    .foregroundColor(date == model.selectedNewDate ? .white : .primary)
                                    .frame(minWidth: 48)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(
                                        date == model.selectedNewDate
                                            ? Color(red: 0.20, green: 0.47, blue: 0.25)
                                            : Color.secondary.opacity(0.10),
                                        in: RoundedRectangle(cornerRadius: 12)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 15)
                    }
                }

                if let error = model.newReleasesError {
                    InlineError(message: error).padding(.horizontal, 15)
                }

                if items.isEmpty {
                    if model.isLoadingNewReleases {
                        ProgressView("正在加载新剧…")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 56)
                    } else {
                        EmptyState(title: "这一天暂无新剧", detail: "可以切换日期看看")
                            .padding(.horizontal, 15)
                        if model.newReleasesError != nil {
                            Button("重试") { Task { await model.loadNewReleases(force: true) } }
                                .font(.footnote)
                                .frame(maxWidth: .infinity)
                        }
                    }
                } else {
                    HStack {
                        Text("新剧上线").font(.headline)
                        Spacer()
                        Text("\(items.count) 部").font(.caption).foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 15)

                    LazyVGrid(columns: columns, spacing: 18) {
                        ForEach(Array(items.enumerated()), id: \.element.seriesId) { index, item in
                            SeriesCard(
                                seriesID: item.seriesId,
                                title: item.title,
                                coverURL: item.coverUrl,
                                subtitle: [item.episodeCount > 0 ? "\(item.episodeCount) 集" : "", item.note, item.heat]
                                    .filter { !$0.isEmpty }.joined(separator: " · ")
                            )
                            .onAppear {
                                if shouldPrefetchMore(index: index, total: items.count) {
                                    Task { await model.loadMoreNewReleases() }
                                }
                            }
                        }
                    }
                    .animation(nil, value: items.count)
                    .padding(.horizontal, 15)

                    PaginationFooter(
                        isLoading: model.isLoadingNewReleases,
                        retryTitle: model.newReleasesError == nil ? nil : (model.newReleasesLoadFailed ? "加载失败，点击重试" : "刷新失败，点击重试"),
                        endTitle: model.newReleasesHasMore ? nil : "当天新剧已加载完",
                        onRetry: {
                            Task {
                                if model.newReleasesLoadFailed {
                                    await model.loadMoreNewReleases()
                                } else {
                                    await model.loadNewReleases(force: true)
                                }
                            }
                        }
                    )
                    .trackFooterVisibility(in: "newReleasesScroll", viewportHeight: scrollViewportHeight) { visible in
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
        .coordinateSpace(name: "newReleasesScroll")
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { scrollViewportHeight = proxy.size.height }
                    .onChange(of: proxy.size.height) { scrollViewportHeight = $0 }
            }
        )
        .background(AmbientBackground())
        .navigationTitle("新剧")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.loadNewReleases(force: true) }
        .onAppear { Task { await model.loadNewReleases() } }
        .onChange(of: model.isLoadingNewReleases) { isLoading in
            if !isLoading { triggerNextPageIfNeeded() }
        }
    }

    private func triggerNextPageIfNeeded() {
        guard !model.player.isPresented,
              footerVisible,
              model.newReleasesHasMore,
              !model.isLoadingNewReleases,
              model.newReleasesError == nil else { return }
        Task { await model.loadMoreNewReleases() }
    }

    private func shouldPrefetchMore(index: Int, total: Int) -> Bool {
        guard !model.player.isPresented,
              total > 0,
              model.newReleasesHasMore,
              !model.isLoadingNewReleases,
              model.newReleasesError == nil else {
            return false
        }
        return index == max(total - 4, 0)
    }

    private func dateLabel(_ key: String) -> String {
        if key == todayKey { return "今天" }
        guard let date = Self.keyFormatter.date(from: key) else { return key }
        return Self.labelFormatter.string(from: date)
    }

    private func dateSuffix(_ key: String) -> String {
        guard let date = Self.keyFormatter.date(from: key) else { return "" }
        return Self.weekdayFormatter.string(from: date)
    }

    private var todayKey: String {
        Self.keyFormatter.string(from: Date())
    }
}
