import SwiftUI

struct AboutView: View {
    private let gold = Color(red: 0.88, green: 0.75, blue: 0.49)

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                dedicationCard

                VStack(spacing: 0) {
                    infoRow("应用名称", "贝小果")
                    Divider().overlay(Color.white.opacity(0.08))
                    infoRow("版本号", version)
                    Divider().overlay(Color.white.opacity(0.08))
                    infoRow("开发者", "Edison")
                    Divider().overlay(Color.white.opacity(0.08))
                    infoRow("最低系统", "iOS 15.0")
                    Divider().overlay(Color.white.opacity(0.08))
                    infoRow("内容 SDK", "openhongguo 1.0.0")
                }
                .padding(.horizontal, 16)
                .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 16))

                Text("感谢你把好时光交给贝小果。")
                    .font(.footnote).foregroundColor(.secondary).padding(.top, 2)
            }
            .padding(16)
        }
        .background(Color.black.ignoresSafeArea())
        .navigationTitle("关于贝小果")
        .navigationBarTitleDisplayMode(.inline)
        .preferredColorScheme(.dark)
    }

    /// One personal card: no duplicated product title and no separate dedication box.
    private var dedicationCard: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(LinearGradient(
                    colors: [Color(red: 0.17, green: 0.15, blue: 0.12), .black, Color(red: 0.10, green: 0.09, blue: 0.08)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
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
                    .resizable().scaledToFit()
                    .frame(width: 92, height: 92)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .stroke(gold.opacity(0.38), lineWidth: 1))
                    .shadow(color: gold.opacity(0.16), radius: 16, y: 4)

                Text("TO 汜忆`模糊`")
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                    .foregroundColor(gold)

                Text("愿每一次打开，都能遇见一点好心情。")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(Color(red: 0.96, green: 0.92, blue: 0.84))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                Text("这份 iOS 小小的特别，留给你。")
                    .font(.subheadline)
                    .foregroundColor(.white.opacity(0.62))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 30)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: 330)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
            .stroke(gold.opacity(0.25), lineWidth: 1))
    }

    private var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        return "\(info["CFBundleShortVersionString"] as? String ?? "未知") (\(info["CFBundleVersion"] as? String ?? "未知"))"
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundColor(.white.opacity(0.56))
            Spacer()
            Text(value).font(.system(size: 15, weight: .medium)).foregroundColor(.white)
        }
        .font(.subheadline)
        .padding(.vertical, 14)
    }
}
