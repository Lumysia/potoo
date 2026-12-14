#if os(iOS)
import PotooAppModel
import SwiftUI
import UIKit

@MainActor final class InGameOverlayWindow {
    static let shared = InGameOverlayWindow()

    private(set) var window: UIWindow?
    private weak var beneath: UIWindow?

    func show(_ overlay: InGameOverlayModel?, play: PlayModel) {
        guard let overlay else {
            hide()
            return
        }
        guard window == nil, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }) else { return }
        let beneath = scene.keyWindow
        let host = OverlayHostingController(rootView: InGameOverlayView(overlay: overlay, play: play), over: beneath?.rootViewController)
        host.view.backgroundColor = .clear
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .normal + 1
        window.rootViewController = host
        window.makeKeyAndVisible()
        self.window = window
        self.beneath = beneath
    }

    func hide() {
        window?.isHidden = true
        window = nil
        beneath?.makeKey()
    }
}

private final class OverlayHostingController: UIHostingController<InGameOverlayView> {
    private let orientations: UIInterfaceOrientationMask

    init(rootView: InGameOverlayView, over game: UIViewController?) {
        orientations = game?.supportedInterfaceOrientations ?? .all
        super.init(rootView: rootView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { orientations }
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
}
#endif
