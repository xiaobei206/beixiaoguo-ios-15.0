import UIKit

/// App-scoped orientation control for the player. iOS does not expose a public
/// API that toggles the system-wide Auto-Rotate switch.
enum PlayerOrientationPolicy {
    static func rotate(toLandscape: Bool, rotationLocked: Bool) {
        let targetMask: UIInterfaceOrientationMask = toLandscape ? .landscape : .portrait
        let targetOrientation: UIInterfaceOrientation = toLandscape ? .landscapeRight : .portrait
        BeixiaoguoAppDelegate.orientationMask = rotationLocked ? targetMask : .allButUpsideDown
        requestOrientation(mask: targetMask, preferred: targetOrientation)
    }

    static func setRotationLocked(_ locked: Bool, landscape: Bool) {
        let currentMask: UIInterfaceOrientationMask = landscape ? .landscape : .portrait
        BeixiaoguoAppDelegate.orientationMask = locked ? currentMask : .allButUpsideDown
        if locked {
            requestOrientation(mask: currentMask, preferred: landscape ? .landscapeRight : .portrait)
        } else {
            requestOrientation(mask: .allButUpsideDown, preferred: nil)
        }
    }

    static func reset() {
        BeixiaoguoAppDelegate.orientationMask = .allButUpsideDown
        requestOrientation(mask: .allButUpsideDown, preferred: nil)
    }

    private static func requestOrientation(
        mask: UIInterfaceOrientationMask,
        preferred: UIInterfaceOrientation?
    ) {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first else {
                if let preferred { applyLegacyOrientation(preferred) }
                return
            }

        if #available(iOS 16.0, *) {
            scene.windows.first(where: { $0.isKeyWindow })?
                .rootViewController?
                .setNeedsUpdateOfSupportedInterfaceOrientations()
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
