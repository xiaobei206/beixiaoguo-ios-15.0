import SwiftUI

struct CoverImage: View {
    let url: String

    private var validURL: URL? {
        guard let value = URL(string: url),
              let scheme = value.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              value.host?.isEmpty == false else { return nil }
        return value
    }

    var body: some View {
        if let validURL {
            AsyncImage(url: validURL) { phase in
                switch phase {
                case .success(let image): image.resizable().scaledToFill()
                case .failure: placeholder
                case .empty: placeholder.overlay(ProgressView().tint(.white))
                @unknown default: placeholder
                }
            }
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(colors: [Color.green.opacity(0.42), Color.orange.opacity(0.24), Color.blue.opacity(0.20)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "play.rectangle.fill").font(.system(size: 28)).foregroundColor(.white.opacity(0.82))
        }
    }
}

/// One fixed poster geometry shared by discovery, ranking, new releases and search.
struct SeriesCard: View {
    let seriesID: String
    let title: String
    let coverURL: String
    var subtitle = ""
    var badge: String? = nil
    var badgeColor: Color = Color.black.opacity(0.68)

    private var displaySubtitle: String {
        let value = subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? "剧集" : value
    }

    var body: some View {
        NavigationLink(destination: SeriesDetailView(seriesID: seriesID)) {
            VStack(alignment: .leading, spacing: 6) {
                Color.clear
                    .frame(maxWidth: .infinity)
                    .aspectRatio(0.72, contentMode: .fit)
                    .overlay(
                        CoverImage(url: coverURL)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .clipped()
                    )
                    .overlay(alignment: .topLeading) {
                        if let badge {
                            Text(badge)
                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(badgeColor, in: Capsule())
                                .padding(7)
                        }
                    }
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))

                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .foregroundColor(.primary)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .frame(height: 36, alignment: .topLeading)
                    .clipped()

                Text(displaySubtitle)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .frame(height: 16, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct EmptyState: View {
    let title: String
    var detail = ""

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "tray").font(.system(size: 36)).foregroundColor(.secondary)
            Text(title).font(.headline)
            if !detail.isEmpty {
                Text(detail).font(.subheadline).foregroundColor(.secondary).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
    }
}

struct InlineError: View {
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
            Text(message).font(.footnote).foregroundColor(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct PaginationFooter: View {
    let isLoading: Bool
    let retryTitle: String?
    let endTitle: String?
    let onRetry: () -> Void

    var body: some View {
        ZStack {
            if isLoading {
                ProgressView("正在加载更多…")
            } else if let title = retryTitle {
                Button(action: onRetry) {
                    Label(title, systemImage: "arrow.clockwise")
                        .font(.footnote)
                }
                .buttonStyle(.plain)
            } else if let title = endTitle {
                Text(title)
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 56)
    }
}

private struct FooterViewportVisibilityKey: PreferenceKey {
    static var defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

extension View {
    /// Reports whether the footer is in or just below the ScrollView viewport.
    /// Non-lazy VStack children can appear before the user reaches the bottom.
    func trackFooterVisibility(
        in coordinateSpaceName: String,
        viewportHeight: CGFloat,
        onChange: @escaping (Bool) -> Void
    ) -> some View {
        background(
            GeometryReader { proxy in
                let frame = proxy.frame(in: .named(coordinateSpaceName))
                let visible = viewportHeight > 0 &&
                    frame.minY <= viewportHeight + 80 &&
                    frame.maxY >= 0
                Color.clear.preference(key: FooterViewportVisibilityKey.self, value: visible)
            }
        )
        .onPreferenceChange(FooterViewportVisibilityKey.self, perform: onChange)
    }
}

struct CoverRow: View {
    let coverURL: String
    let title: String
    let subtitle: String

    var body: some View {
        HStack(spacing: 12) {
            CoverImage(url: coverURL).frame(width: 66, height: 88).clipped()
                .clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 16, weight: .semibold)).lineLimit(2)
                Text(subtitle).font(.caption).foregroundColor(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption).foregroundColor(.secondary)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}


/// A restrained brand-colored ambience used behind the main tabs.
struct AmbientBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { geometry in
            let base = Color(uiColor: .systemGroupedBackground)
            ZStack {
                base
                Circle()
                    .fill(Color(red: 0.25, green: 0.58, blue: 0.20)
                        .opacity(colorScheme == .dark ? 0.24 : 0.12))
                    .frame(width: geometry.size.width * 0.90, height: geometry.size.width * 0.90)
                    .blur(radius: 58)
                    .offset(x: -geometry.size.width * 0.34, y: -geometry.size.height * 0.30)
                Circle()
                    .fill(Color.orange.opacity(colorScheme == .dark ? 0.14 : 0.075))
                    .frame(width: geometry.size.width * 0.78, height: geometry.size.width * 0.78)
                    .blur(radius: 64)
                    .offset(x: geometry.size.width * 0.38, y: geometry.size.height * 0.08)
                Circle()
                    .fill(Color.blue.opacity(colorScheme == .dark ? 0.12 : 0.055))
                    .frame(width: geometry.size.width * 0.90, height: geometry.size.width * 0.90)
                    .blur(radius: 66)
                    .offset(x: -geometry.size.width * 0.23, y: geometry.size.height * 0.48)
                LinearGradient(
                    stops: [
                        .init(color: base.opacity(0.02), location: 0),
                        .init(color: base.opacity(0.22), location: 0.48),
                        .init(color: base.opacity(0.50), location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// A series-specific blurred cover that fades gently into the grouped page background.
struct SeriesBackdrop: View {
    let url: String
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { geometry in
            let base = Color(uiColor: .systemGroupedBackground)
            ZStack(alignment: .top) {
                base
                if !url.isEmpty {
                    CoverImage(url: url)
                        .frame(
                            width: geometry.size.width + 160,
                            height: geometry.size.height * 0.70 + 160
                        )
                        .clipped()
                        .blur(radius: 38)
                        .opacity(colorScheme == .dark ? 0.40 : 0.46)
                        .offset(x: -80, y: -80)
                }
                LinearGradient(
                    stops: [
                        .init(color: base.opacity(0.04), location: 0),
                        .init(color: base.opacity(0.24), location: 0.28),
                        .init(color: base.opacity(0.68), location: 0.62),
                        .init(color: base, location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}
