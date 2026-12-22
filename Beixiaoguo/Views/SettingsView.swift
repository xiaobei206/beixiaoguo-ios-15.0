import SwiftUI
import UIKit
import BeixiaoguoCore

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("beixiaoguo.appearance") private var appearance = "system"
    @EnvironmentObject private var handoffStore: HandoffStore
    @State private var copied = false
    @State private var copyResetTask: Task<Void, Never>?
    @State private var confirmReset = false
    @State private var resetting = false
    @State private var resetStatus: String?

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
            Section("设备接力") {
                Toggle("接收接力播放", isOn: Binding(
                    get: { handoffStore.receiveEnabled },
                    set: { handoffStore.setReceiveEnabled($0, source: "SettingsView") }
                ))
                HandoffStatusRow(receiver: handoffStore.receiver)
                Text(handoffStore.receiveEnabled ? "应用在前台时，附近设备可以将剧集、集数和进度接力到本机。若开启 LocalDevVPN，请先关闭 VPN 再互搜。" : "关闭时不广播本机接力服务。媒体地址和解密密钥不会通过接力协议传输。")
                    .font(.footnote).foregroundColor(.secondary)
            }
            Section("播放") {
                NavigationLink(destination: PlaybackLabView(player: model.player, playbackLab: model.playbackLab)) { Label("播放实验室", systemImage: "waveform.path.ecg") }
                NavigationLink(destination: AboutView()) { Label("关于贝小果", systemImage: "sparkles") }
            }
            Section("匿名与隐私") {
                Label("无需注册账号", systemImage: "person.crop.circle.badge.checkmark")
                Text("内容请求由 openhongguo v1.1.3 匿名 SDK 处理。匿名设备档案、收藏和观看历史保存在本机。诊断事件不会自动上传。")
                    .font(.footnote).foregroundColor(.secondary)
            }
            Section("诊断") {
                NavigationLink(destination: DiagnosticsConfigView(center: model.diagnosticCenter)) {
                    DiagnosticsModeSummaryRow(center: model.diagnosticCenter)
                }
                Button {
                    UIPasteboard.general.string = model.diagnosticReport(fallbackPlaybackReport: model.player.completePlaybackDiagnosticReport)
                    copied = true
                    copyResetTask?.cancel()
                    copyResetTask = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        guard !Task.isCancelled else { return }
                        copied = false
                    }
                } label: {
                    Label(copied ? "诊断信息已复制" : "复制诊断信息",
                          systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                Button {
                    confirmReset = true
                } label: {
                    Label(resetting ? "正在更换匿名设备…" : "更换匿名设备", systemImage: "arrow.clockwise.circle")
                }
                .disabled(resetting || model.startupError != nil)
                if let resetStatus {
                    Text(resetStatus).font(.footnote).foregroundColor(.secondary)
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
        .confirmationDialog(
            "更换匿名设备？",
            isPresented: $confirmReset,
            titleVisibility: .visible
        ) {
            Button("确认更换", role: .destructive) {
                guard !resetting else { return }
                resetting = true
                Task {
                    defer { resetting = false }
                    do {
                        try await model.resetAnonymousDevice()
                        resetStatus = "匿名设备更换成功。收藏、观看历史、播放进度和设置均已保留。"
                    } catch {
                        resetStatus = "更换失败，原匿名身份已保留：" + error.localizedDescription
                    }
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将重新注册一台匿名设备。不会删除收藏、观看历史、播放进度、缓存或设置；新身份不保证一定能解决上游播放问题。")
        }
        .onDisappear { copyResetTask?.cancel() }
        .navigationTitle("设置与诊断").navigationBarTitleDisplayMode(.inline)
    }
}

private struct DiagnosticsModeSummaryRow: View {
    @ObservedObject var center: DiagnosticCenter

    var body: some View {
        HStack {
            Label("诊断模式与开关", systemImage: "slider.horizontal.3")
            Spacer()
            Text(center.config.verbosity.title).font(.caption).foregroundColor(.secondary)
        }
    }
}


private struct HandoffStatusRow: View {
    @ObservedObject var receiver: PhoneHandoffReceiver

    var body: some View {
        Text("当前状态：\(receiver.statusSummary)")
            .font(.caption)
            .foregroundColor(receiver.statusSummary.hasPrefix("已广播") ? .green : (receiver.statusSummary == "未开启" ? .secondary : .orange))
            .fixedSize(horizontal: false, vertical: true)
    }
}
