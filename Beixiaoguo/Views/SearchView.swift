import SwiftUI
import BeixiaoguoCore

struct SearchView: View {
    @EnvironmentObject private var model: AppModel
    @State private var query: String
    @State private var results: [SeriesSummary] = []
    @State private var loading = false
    @State private var errorMessage: String?

    init(initialQuery: String = "") {
        _query = State(initialValue: initialQuery)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                TextField("搜索短剧名称", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit { Task { await runSearch() } }
                if !query.isEmpty {
                    Button {
                        query = ""
                        results = []
                        errorMessage = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
                    }
                }
                Button("搜索") { Task { await runSearch() } }
                    .font(.system(size: 17, weight: .semibold))
                    .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(12)
            .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
            .padding()

            if let errorMessage { InlineError(message: errorMessage).padding(.horizontal) }
            if loading {
                ProgressView("正在搜索…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if results.isEmpty {
                EmptyState(title: "搜索你想看的短剧", detail: "输入剧名，或使用首页的热搜推荐")
                    .frame(maxHeight: .infinity)
            } else {
                List(results, id: \.id) { item in
                    NavigationLink(destination: SeriesDetailView(seriesID: item.id)) {
                        CoverRow(
                            coverURL: item.coverUrl, title: item.title,
                            subtitle: item.episodeCount > 0 ? "\(item.episodeCount) 集" : item.category
                        )
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle("搜索")
        .navigationBarTitleDisplayMode(.inline)
        .background(Color(uiColor: .systemGroupedBackground))
    }

    @MainActor
    private func runSearch() async {
        let normalized = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return }
        loading = true
        errorMessage = nil
        defer { loading = false }
        do {
            results = try await model.search(normalized)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
