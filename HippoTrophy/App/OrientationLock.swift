import UIKit

/// Which way the app may be held. Everything the app supports, unless a
/// screen's own rotate button was tapped: then only that way, which turns the
/// screen even while the iPhone's Portrait Orientation Lock is on. Turning the
/// iPhone itself to match lets go again, so from there it follows the hand.
final class OrientationLock: NSObject, UIApplicationDelegate {
    private static let everyWay = UIInterfaceOrientationMask.allButUpsideDown
    private static var allowed = everyWay

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.allowed
    }

    static func turn(toLandscape: Bool) {
        allowed = toLandscape ? .landscape : .portrait
        apply(allowed)
    }

    /// Called when the iPhone was turned: with the rotation lock on it never is.
    static func deviceTurned() {
        let device = UIDevice.current.orientation
        guard (allowed == .landscape && device.isLandscape) || (allowed == .portrait && device == .portrait) else { return }
        allowed = everyWay
        apply(nil)
    }

    /// Leaving the screen. A screen still held sideways by the button goes
    /// back upright, as the iPhone is.
    static func release() {
        guard allowed != everyWay else { return }
        let wasLandscape = allowed == .landscape
        allowed = everyWay
        apply(wasLandscape ? .portrait : nil)
    }

    private static func apply(_ orientations: UIInterfaceOrientationMask?) {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            // The cover on top is asked, not only the root beneath it.
            var controller = scene.keyWindow?.rootViewController
            while let current = controller {
                current.setNeedsUpdateOfSupportedInterfaceOrientations()
                controller = current.presentedViewController
            }
            if let orientations {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientations))
            }
        }
    }
}
