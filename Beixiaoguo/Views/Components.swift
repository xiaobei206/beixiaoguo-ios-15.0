import SwiftUI

struct CoverImage: View {
    let url: String

    var body: some View {
        AsyncImage(url: URL(string: url)) { phase in
            switch phase {
            case .success(let image): image.resizable().scaledToFill()
            case .failure: placeholder
            case .empty: placeholder.overlay(ProgressView().tint(.white))
            @unknown default: placeholder
            }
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

    var body: some View {
        NavigationLink(destination: SeriesDetailView(seriesID: seriesID)) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topLeading) {
                    CoverImage(url: coverURL)
                        .frame(maxWidth: .infinity)
                        .frame(maxHeight: .infinity)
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
                .frame(maxWidth: .infinity)
                .aspectRatio(0.72, contentMode: .fit)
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

                Text(subtitle.isEmpty ? " " : subtitle)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .frame(height: 16, alignment: .topLeading)
                    .opacity(subtitle.isEmpty ? 0 : 1)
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
