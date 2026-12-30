#if os(iOS)
import UIKit

extension FrameworkImages {
    package static let shared = FrameworkImages(screen: GameWindow.shared)
}

@MainActor package final class GameWindow: GameScreen {
    package static let shared = GameWindow()

    private var window: UIWindow?
    private var left: UIWindow?
    private weak var app: UIWindow?
    private var observers: [NSObjectProtocol] = []

    package var isShown: Bool { window != nil }
    package var isActive: Bool { window?.windowScene?.activationState == .foregroundActive }

    package func show(_ controller: UIViewController, focus: @escaping @MainActor (GameFocus.Event) -> Void) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return }
        app = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        self.window = window
        let center = NotificationCenter.default
        let lifecycle: [(Notification.Name, GameFocus.Event)] = [
            (UIScene.willDeactivateNotification, 0),
            (UIScene.didEnterBackgroundNotification, GameFocus.leftTheApp),
            (UIScene.willEnterForegroundNotification, 2),
            (UIScene.didActivateNotification, 3),
        ]
        observers = lifecycle.map { name, event in
            center.addObserver(forName: name, object: scene, queue: .main) { _ in MainActor.assumeIsolated { focus(event) } }
        }
    }

    package func bringForward() -> Bool {
        guard let window else { return false }
        window.makeKeyAndVisible()
        return true
    }

    package func leave() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        window?.isHidden = true
        left = window
        window = nil
        app?.makeKey()
    }

    package func close() {
        left?.rootViewController = nil
        left = nil
    }
}
#endif
