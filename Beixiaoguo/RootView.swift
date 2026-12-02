import SwiftUI
import UIKit
import BeixiaoguoCore

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @State private var selectedTab = 0

    private var playerPresentation: Binding<Bool> {
        Binding(
            get: { model.player.isPresented },
            set: { presented in
                if !presented && model.player.isPresented {
                    model.player.dismiss()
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

            NavigationView { MineView() }
                .navigationViewStyle(StackNavigationViewStyle())
                .tabItem { Label("我的", systemImage: "person.crop.circle") }
                .tag(3)

            NavigationView { SearchView() }
                .navigationViewStyle(StackNavigationViewStyle())
                .tabItem { Label("搜索", systemImage: "magnifyingglass") }
                .tag(4)
        }
        .tint(Color(red: 0.25, green: 0.58, blue: 0.20))
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            model.player.handleMemoryWarning()
        }
        // Present from the real app root, not from a 1×1 background UIKit view.
        .fullScreenCover(isPresented: playerPresentation) {
            PlayerScreen()
                .environmentObject(model.player)
                .environmentObject(model)
                .interactiveDismissDisabled(true)
        }
    }
}
