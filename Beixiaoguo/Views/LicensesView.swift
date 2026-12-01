import SwiftUI

struct LicensesView: View {
    var body: some View {
        List {
            Section {
                NavigationLink("CENC / Range 加载器（MIT）") {
                    LicenseTextView(title: "MIT License", content: LicenseContents.cencMIT)
                }
                NavigationLink("openhongguo SDK（Apache 2.0）") {
                    LicenseTextView(title: "Apache License 2.0", content: LicenseContents.openhongguoApache)
                }
            } footer: {
                Text("本页展示随贝小果 App 一起分发的完整许可文本。")
            }
        }
        .navigationTitle("开源许可")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct LicenseTextView: View {
    let title: String
    let content: String

    var body: some View {
        ScrollView {
            Text(content)
                .font(.system(.footnote, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .padding(16)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
