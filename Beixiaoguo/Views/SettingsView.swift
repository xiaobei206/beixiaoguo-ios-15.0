import SwiftUI
import UIKit
import BeixiaoguoCore

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("beixiaoguo.appearance") private var appearance = "system"
    @State private var copied = false

    var body: some View {
        Form {
            Section("外观") {
                Picker("显示模式", selection: $appearance) {
                    Text("跟随系统").tag("system")
                    Text("浅色").tag("light")
                    Text("深色").tag("dark")
                }
                .pickerStyle(.segmented)
            }
            Section("播放") {
                NavigationLink(destination: PlaybackLabView()) { Label("播放实验室", systemImage: "waveform.path.ecg") }
                NavigationLink(destination: AboutView()) { Label("关于贝小果", systemImage: "sparkles") }
            }
            Section("匿名与隐私") {
                Label("无需注册账号", systemImage: "person.crop.circle.badge.checkmark")
                Text("内容请求由 openhongguo v1.0.0 匿名 SDK 处理。匿名设备档案、收藏和观看历史保存在本机。诊断事件不会自动上传。")
                    .font(.footnote).foregroundColor(.secondary)
            }
            Section("诊断") {
                Button {
                    UIPasteboard.general.string = model.diagnosticReport()
                    copied = true
                } label: {
                    Label(copied ? "诊断信息已复制" : "复制诊断信息",
                          systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                Text(model.startupError ?? "SDK 初始化正常").font(.footnote).foregroundColor(.secondary)
                Text("报告包括分页、播放器状态、弹幕、预热和投屏事件。复制后由你决定是否分享。")
                    .font(.footnote).foregroundColor(.secondary)
            }
            Section("应用信息") {
                HStack { Text("应用"); Spacer(); Text("贝小果 iOS").foregroundColor(.secondary) }
                HStack {
                    Text("版本"); Spacer()
                    Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "未知")
                        .foregroundColor(.secondary)
                }
                HStack { Text("最低系统"); Spacer(); Text("iOS 15.0").foregroundColor(.secondary) }
                HStack {
                    Text("Bundle ID"); Spacer()
                    Text("com.xiaobei206.beixiaoguo").font(.footnote).foregroundColor(.secondary)
                }
                NavigationLink("开源许可") { LicensesView() }
            }
        }
        .navigationTitle("设置与诊断").navigationBarTitleDisplayMode(.inline)
    }
}
