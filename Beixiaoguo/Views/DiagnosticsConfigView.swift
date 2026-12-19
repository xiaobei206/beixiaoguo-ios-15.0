import SwiftUI
import UIKit
import BeixiaoguoCore

struct DiagnosticsConfigView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var center: DiagnosticCenter
    @State private var copied = false
    @State private var cleared = false
    @State private var feedbackTask: Task<Void, Never>?
    @State private var shareFileURL: URL?
    @State private var showShareSheet = false
    @State private var networkSummary = DiagnosticDeviceProfile.probeNetworkProfile().summary

    init(center: DiagnosticCenter) {
        _center = ObservedObject(wrappedValue: center)
    }

    var body: some View {
        Form {
            Section("诊断模式") {
                Picker("日志粒度", selection: Binding(
                    get: { center.config.verbosity },
                    set: { center.setVerbosity($0) }
                )) {
                    ForEach(DiagnosticVerbosity.allCases) { mode in Text(mode.title).tag(mode) }
                }
                .pickerStyle(.segmented)
                Text(center.config.verbosity.summary).font(.footnote).foregroundColor(.secondary)
            }
            Section("一键场景预设") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(DiagnosticPreset.allCases) { preset in
                            Button {
                                center.applyPreset(preset)
                                networkSummary = DiagnosticDeviceProfile.probeNetworkProfile().summary
                            } label: {
                                Text(preset.title)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(.primary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(Color.secondary.opacity(0.14), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            Section("模块采集与导出开关（独立环形缓冲）") {
                ForEach(DiagnosticDomain.allCases) { domain in
                    Toggle(isOn: Binding(
                        get: { center.config.isEnabled(domain) },
                        set: { center.setDomain(domain, enabled: $0) }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(domain.title).font(.system(size: 15, weight: .medium))
                                Text("(\(center.eventCount(for: domain)), dropped=\(center.droppedCount(for: domain)))")
                                    .font(.caption.monospacedDigit()).foregroundColor(.secondary)
                            }
                            Text(domain.subtitle).font(.caption).foregroundColor(.secondary)
                        }
                    }
                }
            }
            Section("当前设备与网络快照") {
                Text(networkSummary)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
                    .textSelection(.enabled)
                Text("接力接收：\(model.handoffReceiverStatus)")
                    .font(.caption)
                    .foregroundColor(model.handoffReceiverStatus.hasPrefix("已广播") ? .green : .orange)
                Button("刷新网络接口快照") {
                    networkSummary = DiagnosticDeviceProfile.probeNetworkProfile().summary
                }
                .font(.footnote)
            }
            Section("操作") {
                Button {
                    UIPasteboard.general.string = model.diagnosticReport(
                        fallbackPlaybackReport: model.player.completePlaybackDiagnosticReport
                    )
                    copied = true
                    feedbackTask?.cancel()
                    feedbackTask = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        guard !Task.isCancelled else { return }
                        copied = false
                    }
                } label: {
                    Label(copied ? "已复制到剪贴板" : "复制诊断报告",
                          systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                Button {
                    let report = model.diagnosticReport(
                        fallbackPlaybackReport: model.player.completePlaybackDiagnosticReport
                    )
                    if let url = writeTemporaryReportFile(report) {
                        shareFileURL = url
                        showShareSheet = true
                    }
                } label: {
                    Label("导出为 .txt 分享", systemImage: "square.and.arrow.up")
                }
                Button(role: .destructive) {
                    model.clearDiagnosticLogs()
                    cleared = true
                    feedbackTask?.cancel()
                    feedbackTask = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        guard !Task.isCancelled else { return }
                        cleared = false
                    }
                } label: {
                    Label(cleared ? "日志已清空" : "清空全部模块日志（当前 \(center.totalEventCount()) 条）", systemImage: "trash")
                }
            }
            Section("采集说明") {
                Text("模块关闭后不继续采集该域；导出只包含当前开启的模块。诊断内容留在本机，只有你点按复制或分享时才离开应用。")
                    .font(.footnote).foregroundColor(.secondary)
                Text("报告保留排障所需的设备编号、TXT 字段和 URL 参数；分享前可以自行检查内容。")
                    .font(.footnote).foregroundColor(.secondary)
            }
        }
        .navigationTitle("诊断模式与开关")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { networkSummary = DiagnosticDeviceProfile.probeNetworkProfile().summary }
        .onDisappear { feedbackTask?.cancel() }
        .sheet(isPresented: $showShareSheet) {
            if let shareFileURL {
                DiagnosticShareSheet(items: [shareFileURL])
            }
        }
    }

    private func writeTemporaryReportFile(_ content: String) -> URL? {
        let tmpDir = FileManager.default.temporaryDirectory
        if let existing = try? FileManager.default.contentsOfDirectory(at: tmpDir, includingPropertiesForKeys: nil) {
            for item in existing where item.lastPathComponent.hasPrefix("beixiaoguo-diag-") {
                try? FileManager.default.removeItem(at: item)
            }
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let filename = "beixiaoguo-diag-\(center.config.verbosity.rawValue)-\(formatter.string(from: Date())).txt"
        let url = tmpDir.appendingPathComponent(filename)
        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }
}

private struct DiagnosticShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
