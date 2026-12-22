import SwiftUI
import UIKit
import BeixiaoguoCore

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var player: PlayerManager
    @StateObject private var handoffStore = HandoffStore()
    @State private var selectedTab = 0

    init(player: PlayerManager) {
        _player = ObservedObject(wrappedValue: player)
    }

    private var handoffReceiver: PhoneHandoffReceiver { handoffStore.receiver }

    private var playerPresentation: Binding<Bool> {
        Binding(
            get: { player.isPresented },
            set: { presented in
                if !presented && player.isPresented {
                    player.dismiss()
                }
            }
        )
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationView { DiscoverView() }
                .navigationViewStyle(StackNavigationViewStyle())
                .tabItem { Label("推荐", systemImage: "house.fill") }
                .tag(0)

            NavigationView { RankingView() }
                .navigationViewStyle(StackNavigationViewStyle())
                .tabItem { Label("排行榜", systemImage: "chart.bar.fill") }
                .tag(1)

            NavigationView { NewReleasesView() }
                .navigationViewStyle(StackNavigationViewStyle())
                .tabItem { Label("新剧", systemImage: "calendar") }
                .tag(2)

            NavigationView { SearchView() }
                .navigationViewStyle(StackNavigationViewStyle())
                .tabItem { Label("搜索", systemImage: "magnifyingglass") }
                .tag(3)

            NavigationView { MineView() }
                .environmentObject(handoffStore)
                .navigationViewStyle(StackNavigationViewStyle())
                .tabItem { Label("我的", systemImage: "person.crop.circle") }
                .tag(4)
        }
        .tint(Color(red: 0.25, green: 0.58, blue: 0.20))
        .overlay(alignment: .top) {
            if let handoffError = model.lastError {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.white)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("接力未完成")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.white)
                        Text(handoffError)
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.92))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Button {
                        model.lastError = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.white.opacity(0.9))
                    }
                    .accessibilityLabel("关闭接力错误")
                }
                .padding(12)
                .background(Color.red.opacity(0.94), in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 12)
                .padding(.top, 6)
                .zIndex(10)
            }
        }
        .onAppear { syncHandoffReceiver() }
        .onChange(of: scenePhase) { _ in syncHandoffReceiver() }
        .onChange(of: handoffStore.receiveEnabled) { _ in syncHandoffReceiver() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            model.player.handleMemoryWarning()
        }
        .task(id: scenePhase) {
            let foreground = scenePhase == .active
            model.setFollowUpForegroundActive(foreground)
            guard foreground else { return }
            await model.scanFollowUps()
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: 15 * 60 * 1_000_000_000)
                } catch {
                    break
                }
                guard !Task.isCancelled else { break }
                await model.scanFollowUps()
            }
        }
        .alert(item: Binding<FollowUpNotice?>(
            get: { model.activeFollowUpNotice },
            set: { value in
                if value == nil { model.dismissActiveFollowUpNotice() }
            }
        )) { notice in
            Alert(
                title: Text(notice.title),
                message: Text(notice.message),
                dismissButton: .default(Text("知道了"))
            )
        }
        // Present from the real app root, not from a 1×1 background UIKit view.
        .fullScreenCover(isPresented: playerPresentation) {
            PlayerScreen()
                .environmentObject(player)
                .environmentObject(model)
                .interactiveDismissDisabled(true)
        }
        .onChange(of: player.isPresented) { presented in
            if !presented {
                model.presentPendingFollowUpNoticeIfNeeded()
            }
        }
    }

    private func syncHandoffReceiver() {
        handoffReceiver.onStatusChange = { status in
            model.handoffReceiverStatus = status
            model.appendDiagnostic("接力接收状态：\(status)")
        }
        handoffReceiver.onDiagnostic = { level, code, message in
            model.recordDiagnostic(domain: .handoff, level: level, code: code, message: message)
            let persistEvent =
                (code == "HANDOFF_RX_STATE" && (message.contains("state=failed") || message.contains("state=construction_failed"))) ||
                (code == "HANDOFF_RX_REG" && (message.contains("action=add") || message.contains("action=remove"))) ||
                code == "HANDOFF_RX_STOP" ||
                code == "HANDOFF_TOGGLE_SET" ||
                code == "HANDOFF_RX_RETRY" ||
                code == "HANDOFF_RX_RETRY_EXHAUSTED" ||
                (code == "HANDOFF_RX_ACK" && message.contains("accepted=true"))
            if persistEvent {
                model.appendHandoffEvent("\(code) \(message)")
            }
            if (code == "HANDOFF_RX_REG" && message.contains("action=add")) ||
               (code == "HANDOFF_RX_ACK" && message.contains("accepted=true")) ||
               (code == "HANDOFF_TOGGLE_SET" && message.contains("enabled=false")) {
                if model.lastError != nil {
                    model.lastError = nil
                }
            }
        }
        handoffReceiver.onPlay = { seriesID, episode, positionMs in
            let result = await model.receiveHandoff(
                seriesID: seriesID,
                episode: episode,
                positionMs: positionMs
            )
            if result.0 {
                if model.lastError != nil {
                    model.lastError = nil
                }
            } else if !Task.isCancelled {
                model.lastError = result.1
            }
            return result
        }
        handoffReceiver.onError = { message in model.lastError = "接力服务启动失败：" + message }
        handoffReceiver.onCancelPlay = { reason in
            model.cancelActiveInboundHandoff(reason: reason)
        }
        if scenePhase != .background && handoffStore.receiveEnabled {
            handoffReceiver.start()
        } else {
            let reason = !handoffStore.receiveEnabled
                ? "本机已关闭接力播放接收"
                : "本机已退到后台，接力已中止"
            model.cancelActiveInboundHandoff(reason: reason)
            handoffReceiver.stop(cancelReason: reason)
        }
    }
}
