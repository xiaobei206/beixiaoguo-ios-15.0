import AVFoundation
import SwiftUI
import BeixiaoguoCore

@main
struct BeixiaoguoApp: App {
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
            RootView()
                .environmentObject(model)
                .preferredColorScheme(
                    appearance == "light" ? .light :
                    appearance == "dark" ? .dark : nil
                )
                .onChange(of: scenePhase) { phase in
                    if phase != .active { model.player.saveProgress() }
                }
        }
    }
}
