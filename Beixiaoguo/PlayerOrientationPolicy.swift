import UIKit

/// App-scoped orientation control for the player. iOS does not expose a public
/// API that toggles the system-wide Auto-Rotate switch.
enum PlayerOrientationPolicy {
    static func rotate(toLandscape: Bool, rotationLocked: Bool) {
        let targetMask: UIInterfaceOrientationMask = toLandscape ? .landscape : .portrait
        let targetOrientation = preferredOrientation(landscape: toLandscape) ?? (toLandscape ? .landscapeRight : .portrait)
        BeixiaoguoAppDelegate.orientationMask = rotationLocked ? targetMask : .allButUpsideDown
        requestOrientation(mask: targetMask, preferred: targetOrientation)
    }

    static func setRotationLocked(_ locked: Bool, landscape: Bool) {
        let currentMask: UIInterfaceOrientationMask = landscape ? .landscape : .portrait
        BeixiaoguoAppDelegate.orientationMask = locked ? currentMask : .allButUpsideDown
        if locked {
            requestOrientation(mask: currentMask, preferred: preferredOrientation(landscape: landscape) ?? (landscape ? .landscapeRight : .portrait))
        } else {
            requestOrientation(mask: .allButUpsideDown, preferred: nil)
        }
    }

    static func reset() {
        BeixiaoguoAppDelegate.orientationMask = .allButUpsideDown
        requestOrientation(mask: .allButUpsideDown, preferred: nil)
    }

    private static func preferredOrientation(landscape: Bool) -> UIInterfaceOrientation? {
        guard let orientation = activeScene()?.interfaceOrientation else { return nil }
        if landscape, orientation == .landscapeLeft || orientation == .landscapeRight {
            return orientation
        }
        if !landscape, orientation == .portrait || orientation == .portraitUpsideDown {
            return orientation
        }
        return nil
    }

    private static func activeScene() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first(where: {
            $0.activationState == .foregroundActive && $0.windows.contains(where: \.isKeyWindow)
        }) ?? scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
    }

    private static func topViewController(from root: UIViewController?) -> UIViewController? {
        if let presented = root?.presentedViewController {
            return topViewController(from: presented)
        }
        if let navigation = root as? UINavigationController {
            return topViewController(from: navigation.visibleViewController)
        }
        if let tabs = root as? UITabBarController {
            return topViewController(from: tabs.selectedViewController)
        }
        return root
    }

    private static func requestOrientation(
        mask: UIInterfaceOrientationMask,
        preferred: UIInterfaceOrientation?
    ) {
        guard let scene = activeScene() else {
            if let preferred { applyLegacyOrientation(preferred) }
            return
        }
        let topController = scene.windows.first(where: \.isKeyWindow)?.rootViewController
        let presenter = topViewController(from: topController)

        if #available(iOS 16.0, *) {
            presenter?.setNeedsUpdateOfSupportedInterfaceOrientations()
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
        } else if let preferred {
            applyLegacyOrientation(preferred)
        } else {
            UIViewController.attemptRotationToDeviceOrientation()
        }
    }

    private static func applyLegacyOrientation(_ orientation: UIInterfaceOrientation) {
        UIDevice.current.setValue(orientation.rawValue, forKey: "orientation")
        UIViewController.attemptRotationToDeviceOrientation()
    }
}
