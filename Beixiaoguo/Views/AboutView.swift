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
                    infoRow("应用名称 · App Name", "贝小果 · Beixiaoguo")
                    Divider().overlay(Color.primary.opacity(0.08))
                    infoRow("版本号 · Version", version)
                    Divider().overlay(Color.primary.opacity(0.08))
                    infoRow("开发者 · Developer", "Edison")
                    Divider().overlay(Color.primary.opacity(0.08))
                    infoRow("最低系统 · Minimum iOS", "iOS 15.0+")
                    Divider().overlay(Color.primary.opacity(0.08))
                    infoRow("内容 SDK · Content SDK", "openhongguo 1.0.0")
                }
                .padding(.horizontal, 16)
                .background(
                    Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )

                Text("感谢你把好时光交给贝小果。\nThanks for sharing your good moments with Beixiaoguo.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .padding(.top, 2)
            }
            .padding(16)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("关于贝小果 · About")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// One personal card adapts its palette to the system appearance.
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

            VStack(spacing: 16) {
                Image("BeixiaoguoBrand")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 92, height: 92)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .stroke(gold.opacity(0.38), lineWidth: 1)
                    )
                    .shadow(color: gold.opacity(0.16), radius: 16, y: 4)

                Text("TO 汜忆`模糊`")
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                    .foregroundColor(gold)

                Text("愿每一次打开，都能遇见一点好心情。\nA little joy, every time you open the app.")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(dedicationTextColor)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)

                Text("这份 iOS 小小的特别，留给你。\nA little iOS app, made just for you.")
                    .font(.subheadline)
                    .foregroundColor(dedicationSecondaryColor)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 30)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: 350)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(gold.opacity(0.25), lineWidth: 1)
        )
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
