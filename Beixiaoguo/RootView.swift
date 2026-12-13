import SwiftUI
import UIKit
import BeixiaoguoCore

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var player: PlayerManager
    @AppStorage("beixiaoguo.handoff.receiveEnabled") private var handoffReceiveEnabled = false
    @StateObject private var handoffReceiver = PhoneHandoffReceiver()
    @State private var selectedTab = 0

    init(player: PlayerManager) {
        _player = ObservedObject(wrappedValue: player)
    }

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
                .navigationViewStyle(StackNavigationViewStyle())
                .tabItem { Label("我的", systemImage: "person.crop.circle") }
                .tag(4)
        }
        .tint(Color(red: 0.25, green: 0.58, blue: 0.20))
        .onAppear { syncHandoffReceiver() }
        .onChange(of: scenePhase) { _ in syncHandoffReceiver() }
        .onChange(of: handoffReceiveEnabled) { _ in syncHandoffReceiver() }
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
        handoffReceiver.onPlay = { seriesID, episode, positionMs in
            Task { @MainActor in
                let (_, message) = await model.receiveHandoff(seriesID: seriesID, episode: episode, positionMs: positionMs)
                if !message.isEmpty { model.lastError = message }
            }
        }
        handoffReceiver.onError = { message in model.lastError = "接力服务启动失败：" + message }
        if scenePhase == .active && handoffReceiveEnabled {
            handoffReceiver.start()
        } else {
            handoffReceiver.stop()
        }
    }
}
