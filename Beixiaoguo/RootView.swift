import SwiftUI
import UIKit
import BeixiaoguoCore

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @State private var selectedTab = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationView { DiscoverView() }.navigationViewStyle(StackNavigationViewStyle())
                .tabItem { Label("推荐", systemImage: "house.fill") }.tag(0)
            NavigationView { RankingView() }.navigationViewStyle(StackNavigationViewStyle())
                .tabItem { Label("排行榜", systemImage: "chart.bar.fill") }.tag(1)
            NavigationView { NewReleasesView() }.navigationViewStyle(StackNavigationViewStyle())
                .tabItem { Label("新剧", systemImage: "calendar") }.tag(2)
            NavigationView { SearchView() }.navigationViewStyle(StackNavigationViewStyle())
                .tabItem { Label("搜索", systemImage: "magnifyingglass") }.tag(3)
            NavigationView { MineView() }.navigationViewStyle(StackNavigationViewStyle())
                .tabItem { Label("我的", systemImage: "person.crop.circle") }.tag(4)
        }
        .tint(Color(red: 0.25, green: 0.58, blue: 0.20))
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            model.player.handleMemoryWarning()
        }
        .background {
            PlayerPresentationBridge(player: model.player, model: model)
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
