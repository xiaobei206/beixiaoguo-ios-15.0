import SwiftUI
import BeixiaoguoCore

struct NewReleasesView: View {
    @EnvironmentObject private var model: AppModel
    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 12)]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 15) {
                if !model.newDates.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(model.newDates, id: \.self) { date in
                                Button { Task { await model.selectNewDate(date) } } label: {
                                    VStack(spacing: 3) {
                                        Text(dateLabel(date)).font(.subheadline.weight(date == model.selectedNewDate ? .semibold : .medium))
                                        Text(dateSuffix(date)).font(.caption2).opacity(0.8)
                                    }
                                    .foregroundColor(date == model.selectedNewDate ? .white : .primary)
                                    .frame(minWidth: 48).padding(.horizontal, 10).padding(.vertical, 8)
                                    .background(date == model.selectedNewDate
                                        ? Color(red: 0.20, green: 0.47, blue: 0.25)
                                        : Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 15)
                    }
                }
                if let error = model.lastError { InlineError(message: error).padding(.horizontal, 15) }
                if model.newReleases.isEmpty && !model.isLoadingNewReleases {
                    EmptyState(title: "这一天暂无新剧", detail: "可以切换日期看看").padding(.horizontal, 15)
                } else {
                    HStack {
                        Text("新剧上线").font(.headline)
                        Spacer()
                        Text("\(model.newReleases.count) 部").font(.caption).foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 15)
                    LazyVGrid(columns: columns, spacing: 18) {
                        ForEach(Array(model.newReleases.enumerated()), id: \.element.seriesId) { index, item in
                            SeriesCard(
                                seriesID: item.seriesId, title: item.title, coverURL: item.coverUrl,
                                subtitle: [item.note, item.episodeCount > 0 ? "\(item.episodeCount) 集" : "", item.heat]
                                    .filter { !$0.isEmpty }.joined(separator: " · ")
                            )
                            .onAppear {
                                if index >= model.newReleases.count - 6 { Task { await model.loadMoreNewReleases() } }
                            }
                        }
                    }
                    .padding(.horizontal, 15)
                }
                if model.isLoadingNewReleases {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 18)
                } else if !model.newReleasesHasMore && !model.newReleases.isEmpty {
                    Text("当天新剧已加载完").font(.caption).foregroundColor(.secondary)
                        .frame(maxWidth: .infinity).padding(.vertical, 14)
                }
            }
            .padding(.top, 12).padding(.bottom, 24)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("新剧").navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.loadNewReleases(force: true) }
        .task { if model.newReleases.isEmpty { await model.loadNewReleases() } }
    }

    private func dateLabel(_ key: String) -> String {
        if key == todayKey { return "今天" }
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd"
        guard let date = f.date(from: key) else { return key }
        f.dateFormat = "M/d"; return f.string(from: date)
    }

    private func dateSuffix(_ key: String) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd"
        guard let date = f.date(from: key) else { return "" }
        f.locale = Locale(identifier: "zh_CN"); f.dateFormat = "EEE"; return f.string(from: date)
    }

    private var todayKey: String {
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd"; return f.string(from: Date())
    }
}
