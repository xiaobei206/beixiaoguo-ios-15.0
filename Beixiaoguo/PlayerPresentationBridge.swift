import SwiftUI
import UIKit
import Combine
import BeixiaoguoCore

/// Presents the player from UIKit so its hosting controller can request hidden
/// home-indicator and status-bar presentation on iOS 15 as well as newer systems.
struct PlayerPresentationBridge: UIViewControllerRepresentable {
    @ObservedObject var player: PlayerManager
    let model: AppModel

    func makeUIViewController(context: Context) -> PlayerPresentationController {
        PlayerPresentationController()
    }

    func updateUIViewController(_ controller: PlayerPresentationController, context: Context) {
        controller.update(player: player, model: model, shouldPresent: player.isPresented)
    }
}

@MainActor
final class PlayerPresentationController: UIViewController {
    private weak var player: PlayerManager?
    private weak var model: AppModel?
    private var shouldPresentPlayer = false
    private var playerController: PlayerFullscreenHostingController?
    private var presentationObservation: AnyCancellable?

    override func loadView() {
        let view = UIView(frame: .zero)
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        self.view = view
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        reconcilePresentation()
    }

    func update(player: PlayerManager, model: AppModel, shouldPresent: Bool) {
        if self.player !== player {
            self.player = player
            presentationObservation = player.$isPresented
                .removeDuplicates()
                .sink { [weak self] value in
                    DispatchQueue.main.async {
                        guard let self else { return }
                        self.shouldPresentPlayer = value
                        self.reconcilePresentation()
                    }
                }
        }
        self.model = model
        shouldPresentPlayer = shouldPresent
        DispatchQueue.main.async { [weak self] in
            self?.reconcilePresentation()
        }
    }

    private func reconcilePresentation() {
        // A full-screen modal can temporarily remove this anchor view from the
        // window hierarchy. Dismissal must still run when the published player
        // state flips to false, even when the anchor itself is off-window.
        if !shouldPresentPlayer {
            guard let controller = playerController else { return }
            controller.dismiss(animated: false) { [weak self, weak controller] in
                guard let self, self.playerController === controller else { return }
                self.playerController = nil
            }
            return
        }

        guard isViewLoaded, view.window != nil,
              playerController == nil,
              presentedViewController == nil,
              let player,
              let model else { return }

        let controller = PlayerFullscreenHostingController(player: player, model: model)
        controller.modalPresentationStyle = .fullScreen
        controller.isModalInPresentation = true
        playerController = controller
        present(controller, animated: false)
    }
}

@MainActor
private final class PlayerFullscreenHostingController: UIHostingController<AnyView> {
    init(player: PlayerManager, model: AppModel) {
        let screen = PlayerScreen()
            .environmentObject(player)
            .environmentObject(model)
        super.init(rootView: AnyView(screen))
    }

    @objc required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("PlayerFullscreenHostingController is programmatic only")
    }

    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { [.bottom] }
    override var prefersStatusBarHidden: Bool { true }
    override var shouldAutorotate: Bool { true }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        BeixiaoguoAppDelegate.orientationMask
    }
}
