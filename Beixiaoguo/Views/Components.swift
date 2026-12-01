import SwiftUI

struct SeriesCard: View {
    let seriesID: String
    let title: String
    let coverURL: String
    var subtitle: String = ""

    var body: some View {
        NavigationLink(destination: SeriesDetailView(seriesID: seriesID)) {
            VStack(alignment: .leading, spacing: 7) {
                AsyncImage(url: URL(string: coverURL)) { phase in
                    switch phase {
                    case .success(let image): image.resizable().scaledToFill()
                    case .failure: placeholder
                    case .empty: placeholder.overlay(ProgressView().tint(.white))
                    @unknown default: placeholder
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 174)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 12))
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .foregroundColor(.primary)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.caption).foregroundColor(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(colors: [.green.opacity(0.45), .orange.opacity(0.35)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "play.rectangle.fill")
                .font(.system(size: 30)).foregroundColor(.white.opacity(0.8))
        }
    }
}

struct EmptyState: View {
    let title: String
    var detail: String = ""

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
            AsyncImage(url: URL(string: coverURL)) { phase in
                if case .success(let image) = phase {
                    image.resizable().scaledToFill()
                } else {
                    RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.15))
                        .overlay(Image(systemName: "play.fill").foregroundColor(.secondary))
                }
            }
            .frame(width: 66, height: 88)
            .clipped()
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
