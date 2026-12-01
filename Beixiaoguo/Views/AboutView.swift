import SwiftUI

struct AboutView: View {
    private let gold = Color(red: 0.88, green: 0.75, blue: 0.49)
    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                ZStack {
                    RoundedRectangle(cornerRadius: 22).fill(LinearGradient(
                        colors: [Color(red: 0.17, green: 0.15, blue: 0.12), .black, Color(red: 0.10, green: 0.09, blue: 0.08)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    ))
                    GeometryReader { geometry in
                        ForEach(0..<14, id: \.self) { index in
                            Image(systemName: index.isMultiple(of: 3) ? "sparkle" : "star")
                                .font(.system(size: index.isMultiple(of: 3) ? 15 : 8))
                                .foregroundColor(gold.opacity(index.isMultiple(of: 3) ? 0.72 : 0.32))
                                .position(x: geometry.size.width * CGFloat((index * 37 % 91 + 5)) / 100,
                                          y: geometry.size.height * CGFloat((index * 23 % 83 + 7)) / 100)
                        }
                    }
                    VStack(spacing: 10) {
                        Text("✦").font(.system(size: 35, weight: .light)).foregroundColor(gold)
                        Text("贝小果").font(.system(size: 31, weight: .bold, design: .rounded)).foregroundColor(gold)
                        Text("让好剧，轻松一点。").font(.system(size: 17, weight: .medium))
                            .foregroundColor(Color(red: 0.96, green: 0.92, blue: 0.84))
                        Text("A LITTLE JOY IN EVERY PLAY")
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .tracking(2).foregroundColor(gold.opacity(0.82)).padding(.top, 4)
                        Text("MADE WITH CARE").font(.system(size: 9, weight: .medium, design: .rounded))
                            .tracking(2.2).foregroundColor(.white.opacity(0.52))
                    }
                    .padding(.vertical, 35)
                }
                .frame(height: 285).clipShape(RoundedRectangle(cornerRadius: 22))
                .overlay(RoundedRectangle(cornerRadius: 22).stroke(gold.opacity(0.24), lineWidth: 1))

                VStack(spacing: 8) {
                    Text("TO 汜忆`模糊`")
                        .font(.system(size: 17, weight: .semibold, design: .rounded)).foregroundColor(gold)
                    Text("愿每一次打开，都能遇见一点好心情。")
                        .font(.subheadline).foregroundColor(.white.opacity(0.72)).multilineTextAlignment(.center)
                    Text("这份 iOS 小小的特别，留给你。")
                        .font(.caption).foregroundColor(.white.opacity(0.48))
                }
                .frame(maxWidth: .infinity).padding(.vertical, 22).padding(.horizontal, 18)
                .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 17))
                .overlay(RoundedRectangle(cornerRadius: 17).stroke(gold.opacity(0.15), lineWidth: 1))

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
                .padding(.horizontal, 16).background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 16))
                Text("感谢你把好时光交给贝小果。").font(.footnote).foregroundColor(.secondary).padding(.top, 3)
            }
            .padding(16)
        }
        .background(Color.black.ignoresSafeArea())
        .navigationTitle("关于贝小果").navigationBarTitleDisplayMode(.inline).preferredColorScheme(.dark)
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
        .font(.subheadline).padding(.vertical, 14)
    }
}
