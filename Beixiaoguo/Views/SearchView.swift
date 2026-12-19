import SwiftUI
import BeixiaoguoCore

struct SearchView: View {
    @EnvironmentObject private var model: AppModel
    @State private var query: String
    @State private var results: [SeriesSummary] = []
    @State private var cursor = ""
    @State private var hasMore = false
    @State private var loading = false
    @State private var errorMessage: String?
    @State private var searchTask: Task<Void, Never>?
    @State private var suggestionDebounceTask: Task<Void, Never>?
    @State private var searchGeneration = UUID()
    @State private var footerVisible = false
    @State private var scrollViewportHeight: CGFloat = 0
    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 12)]

    init(initialQuery: String = "") { _query = State(initialValue: initialQuery) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                TextField("搜索短剧名称", text: $query)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
                    .onSubmit { startSearch(reset: true) }
                if !query.isEmpty {
                    Button {
                        searchTask?.cancel()
                        searchGeneration = UUID()
                        searchTask = nil
                        loading = false
                        query = ""
                        results = []
                        cursor = ""
                        hasMore = false
                        errorMessage = nil
                        footerVisible = false
                    } label: { Image(systemName: "xmark.circle.fill").foregroundColor(.secondary) }
                }
                Button("搜索") { startSearch(reset: true) }
                    .font(.system(size: 16, weight: .semibold))
                    .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(12).background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal, 15).padding(.vertical, 10)

            if let errorMessage { InlineError(message: errorMessage).padding(.horizontal, 15).padding(.bottom, 8) }

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if results.isEmpty && !loading {
                        if !model.suggestions.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("搜索联想").font(.headline)
                                FlowChips(items: model.suggestions) { text in
                                    query = text; startSearch(reset: true)
                                }
                            }
                        }
                        if let hot = model.hotSearch {
                            if !hot.guesses.isEmpty {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text("猜你想搜").font(.headline)
                                    FlowChips(items: hot.guesses.prefix(15).map(\.title)) { text in
                                        query = text; startSearch(reset: true)
                                    }
                                }
                            }
                            ForEach(Array(hot.boards.enumerated()), id: \.offset) { _, board in
                                VStack(alignment: .leading, spacing: 9) {
                                    HStack { Text(board.name).font(.headline); Spacer(); Image(systemName: "flame.fill").foregroundColor(.orange) }
                                    ForEach(Array(board.items.prefix(8).enumerated()), id: \.offset) { index, item in
                                        Button {
                                            query = item.title; startSearch(reset: true)
                                        } label: {
                                            HStack(spacing: 10) {
                                                Text("\(index + 1)").font(.system(size: 14, weight: .bold, design: .rounded))
                                                    .foregroundColor(index < 3 ? .orange : .secondary).frame(width: 22)
                                                Text(item.title).font(.subheadline).foregroundColor(.primary).lineLimit(1)
                                                Spacer()
                                                Text(item.heat).font(.caption2).foregroundColor(.secondary)
                                            }
                                            .padding(.vertical, 5)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                        if model.suggestions.isEmpty && model.hotSearch == nil {
                            EmptyState(title: "搜索你想看的短剧", detail: "输入剧名，或等待热搜推荐加载")
                        }
                    } else if !results.isEmpty {
                        HStack {
                            Text("搜索结果").font(.headline)
                            Spacer()
                            Text("\(results.count) 部").font(.caption).foregroundColor(.secondary)
                        }
                        LazyVGrid(columns: columns, spacing: 18) {
                            ForEach(Array(results.enumerated()), id: \.element.id) { index, item in
                                SeriesCard(seriesID: item.id, title: item.title, coverURL: item.coverUrl,
                                           subtitle: item.episodeCount > 0 ? "\(item.episodeCount) 集" : item.category)
                                    .onAppear {
                                        if !model.player.isPresented && index >= results.count - 5 && hasMore && !loading {
                                            startSearch(reset: false)
                                        }
                                    }
                            }
                        }
                        PaginationFooter(
                            isLoading: loading,
                            retryTitle: errorMessage == nil ? nil : "重试加载",
                            endTitle: hasMore ? nil : "已加载全部",
                            onRetry: { startSearch(reset: false) }
                        )
                        .trackFooterVisibility(in: "searchScroll", viewportHeight: scrollViewportHeight) { visible in
                            footerVisible = visible
                            if visible { triggerNextPageIfNeeded() }
                        }
                        .onAppear {
                            if footerVisible { triggerNextPageIfNeeded() }
                        }
                        .onDisappear { footerVisible = false }
                    }
                    if loading && results.isEmpty { ProgressView().frame(maxWidth: .infinity).padding(.vertical, 18) }
                }
                .padding(.horizontal, 15).padding(.top, 8).padding(.bottom, 26)
            }
            .coordinateSpace(name: "searchScroll")
            .background(
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { scrollViewportHeight = proxy.size.height }
                        .onChange(of: proxy.size.height) { scrollViewportHeight = $0 }
                }
            )
        }
        .background(AmbientBackground())
        .navigationTitle("搜索").navigationBarTitleDisplayMode(.inline)
        .task {
            await model.loadHotSearch()
            if !query.isEmpty { startSearch(reset: true) }
        }
        .onChange(of: loading) { isLoading in
            if !isLoading { triggerNextPageIfNeeded() }
        }
        .onChange(of: query) { value in
            suggestionDebounceTask?.cancel()
            suggestionDebounceTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled, value == query else { return }
                await model.loadSuggestions(value)
            }
        }
        .onDisappear {
            searchGeneration = UUID()
            searchTask?.cancel()
            searchTask = nil
            suggestionDebounceTask?.cancel()
            loading = false
            footerVisible = false
        }
    }

    private func startSearch(reset: Bool) {
        if !reset && (loading || searchTask != nil) { return }
        searchTask?.cancel()
        let generation = UUID()
        searchGeneration = generation
        if reset {
            results = []
            cursor = ""
            hasMore = false
            footerVisible = false
        }
        loading = true
        errorMessage = nil
        searchTask = Task { @MainActor in
            await runSearch(reset: reset, generation: generation)
        }
    }

    private func triggerNextPageIfNeeded() {
        guard !model.player.isPresented, footerVisible, hasMore, !loading, searchTask == nil, errorMessage == nil else { return }
        startSearch(reset: false)
    }

    @MainActor
    private func runSearch(reset: Bool, generation: UUID) async {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else {
            if searchGeneration == generation { searchTask = nil; loading = false }
            return
        }
        if reset { cursor = ""; hasMore = false }
        let requestedCursor = cursor
        do {
            let page = try await model.searchPage(keyword, cursor: requestedCursor)
            guard !Task.isCancelled, searchGeneration == generation else { return }
            var addedCount = page.items.count
            if reset {
                results = page.items
            } else {
                var known = Set(results.map(\.id))
                let additions = page.items.filter { known.insert($0.id).inserted }
                addedCount = additions.count
                results.append(contentsOf: additions)
            }
            cursor = page.cursor
            let cursorAdvanced = !page.cursor.isEmpty && page.cursor != requestedCursor
            hasMore = page.hasMore && !page.cursor.isEmpty && (reset || cursorAdvanced || addedCount > 0)
            errorMessage = nil
        } catch {
            guard !Task.isCancelled, searchGeneration == generation else { return }
            errorMessage = error.localizedDescription
        }
        if searchGeneration == generation {
            searchTask = nil
            loading = false
        }
    }

}

private struct FlowChips: View {
    let items: [String]
    let onSelect: (String) -> Void
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), alignment: .leading)], alignment: .leading, spacing: 8) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                Button { onSelect(item) } label: {
                    Text(item).font(.subheadline).lineLimit(1).foregroundColor(.primary)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(Color.secondary.opacity(0.10), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }
}
