import SwiftUI

struct AboutView: View {
    @Environment(\.colorScheme) private var colorScheme

    private var gold: Color {
        colorScheme == .dark
            ? Color(red: 0.88, green: 0.75, blue: 0.49)
            : Color(red: 0.48, green: 0.33, blue: 0.12)
    }

    private var cardGradient: [Color] {
        if colorScheme == .dark {
            return [
                Color(red: 0.17, green: 0.15, blue: 0.12),
                Color(uiColor: .secondarySystemBackground),
                Color(red: 0.10, green: 0.09, blue: 0.08)
            ]
        }
        return [
            Color(red: 1.00, green: 0.99, blue: 0.95),
            Color(red: 1.00, green: 1.00, blue: 1.00),
            Color(red: 0.97, green: 0.94, blue: 0.86)
        ]
    }

    private var dedicationTextColor: Color {
        colorScheme == .dark
            ? Color(red: 0.96, green: 0.92, blue: 0.84)
            : Color(red: 0.20, green: 0.17, blue: 0.12)
    }

    private var dedicationSecondaryColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.68) : Color.primary.opacity(0.68)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                dedicationCard

                VStack(spacing: 0) {
                    infoRow("App Name", "Beixiaoguo")
                    Divider().overlay(Color.primary.opacity(0.08))
                    infoRow("Version", version)
                    Divider().overlay(Color.primary.opacity(0.08))
                    infoRow("Developer", "Edison")
                    Divider().overlay(Color.primary.opacity(0.08))
                    infoRow("Minimum iOS", "iOS 15.0+")
                    Divider().overlay(Color.primary.opacity(0.08))
                    infoRow("Content SDK", "openhongguo 1.1.0")
                }
                .padding(.horizontal, 16)
                .background(
                    Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )

                Text("感谢你把好时光交给贝小果。")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .padding(.top, 2)
            }
            .padding(16)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// A quiet, personal card with an ornamental heart instead of the app logo.
    private var dedicationCard: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(LinearGradient(
                    colors: cardGradient,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))

            GeometryReader { geometry in
                ForEach(0..<18, id: \.self) { index in
                    Image(systemName: index.isMultiple(of: 3) ? "sparkle" : "star")
                        .font(.system(size: index.isMultiple(of: 3) ? 15 : 8))
                        .foregroundColor(gold.opacity(index.isMultiple(of: 3) ? 0.68 : 0.25))
                        .position(
                            x: geometry.size.width * CGFloat((index * 37 % 91 + 5)) / 100,
                            y: geometry.size.height * CGFloat((index * 23 % 83 + 7)) / 100
                        )
                }
            }

            VStack(spacing: 14) {
                dedicationEmblem

                Text("TO 汜忆`模糊`")
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                    .foregroundColor(gold)

                Text("你负责开心，我负责一直偏心。")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundColor(dedicationTextColor)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)

                Text("A little iOS app, made just for you.")
                    .font(.system(size: 10, weight: .regular, design: .serif).italic())
                    .foregroundColor(dedicationSecondaryColor.opacity(0.72))
                    .tracking(0.25)
                    .multilineTextAlignment(.center)
                    .padding(.top, -7)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 28)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: 340)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(gold.opacity(0.25), lineWidth: 1)
        )
    }

    private var dedicationEmblem: some View {
        ZStack {
            Circle()
                .fill(LinearGradient(
                    colors: [
                        Color(red: 0.43, green: 0.25, blue: 0.40),
                        Color(red: 0.76, green: 0.48, blue: 0.49),
                        Color(red: 0.88, green: 0.71, blue: 0.56)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))

            Circle()
                .stroke(Color.white.opacity(0.38), lineWidth: 1)
                .padding(5)

            Image(systemName: "heart.fill")
                .font(.system(size: 34, weight: .regular))
                .foregroundColor(Color(red: 1.00, green: 0.91, blue: 0.84))
                .shadow(color: Color.black.opacity(0.16), radius: 5, y: 2)

            Image(systemName: "sparkle")
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(.white.opacity(0.92))
                .offset(x: 19, y: -19)

            Image(systemName: "sparkle")
                .font(.system(size: 8, weight: .medium))
                .foregroundColor(.white.opacity(0.72))
                .offset(x: -20, y: 16)
        }
        .frame(width: 82, height: 82)
        .shadow(color: Color(red: 0.52, green: 0.30, blue: 0.42).opacity(0.20), radius: 15, y: 5)
        .accessibilityHidden(true)
    }

    private var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        return "\(info["CFBundleShortVersionString"] as? String ?? "未知") (\(info["CFBundleVersion"] as? String ?? "未知"))"
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .foregroundColor(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(.primary)
                .multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
        .padding(.vertical, 14)
    }
}
