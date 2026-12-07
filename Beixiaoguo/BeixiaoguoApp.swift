import AVFoundation
import SwiftUI
import UIKit
import BeixiaoguoCore

final class BeixiaoguoAppDelegate: NSObject, UIApplicationDelegate {
    static var orientationMask: UIInterfaceOrientationMask = .allButUpsideDown

    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        Self.orientationMask
    }
}

@main
struct BeixiaoguoApp: App {
    @UIApplicationDelegateAdaptor(BeixiaoguoAppDelegate.self) private var appDelegate
    @StateObject private var model: AppModel
    @AppStorage("beixiaoguo.appearance") private var appearance = "system"
    @Environment(\.scenePhase) private var scenePhase

    init() {
        URLCache.shared = URLCache(memoryCapacity: 64 * 1024 * 1024,
                                   diskCapacity: 256 * 1024 * 1024,
                                   diskPath: "BeixiaoguoCovers")
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        _model = StateObject(wrappedValue: AppModel())
    }

    var body: some Scene {
        WindowGroup {
            RootView(player: model.player)
                .environmentObject(model)
                .preferredColorScheme(
                    appearance == "light" ? .light :
                    appearance == "dark" ? .dark : nil
                )
                .onChange(of: scenePhase) { phase in
                    switch phase {
                    case .background:
                        model.player.applicationDidEnterBackground()
                    case .active:
                        model.player.applicationWillEnterForeground()
                    case .inactive:
                        model.player.applicationWillResignActive()
                        model.player.saveProgress()
                    @unknown default:
                        model.player.saveProgress()
                    }
                }
        }
    }
}
