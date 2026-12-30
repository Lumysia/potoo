#if os(iOS)
import PotooAppModel
import SwiftUI
import UIKit

@MainActor final class InGameOverlayWindow {
    static let shared = InGameOverlayWindow()

    private(set) var window: UIWindow?
    private weak var beneath: UIWindow?

    func show(_ overlay: InGameOverlayModel?, app: AppModel, players: PlayersModel) {
        guard let overlay else {
            hide()
            return
        }
        guard window == nil, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }) else { return }
        let beneath = scene.keyWindow
        let host = GameCoverController(rootView: OverlayRoot(overlay: overlay, app: app, players: players), over: beneath?.rootViewController)
        host.view.backgroundColor = .clear
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .normal + 1
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = host
        window.makeKeyAndVisible()
        self.window = window
        self.beneath = beneath
    }

    func hide() {
        window?.isHidden = true
        window = nil
        if beneath?.isHidden == false { beneath?.makeKey() }
    }
}

private struct OverlayRoot: View {
    let overlay: InGameOverlayModel
    let app: AppModel
    let players: PlayersModel

    var body: some View {
        InGameOverlayView(overlay: overlay, play: app.play)
            .takesReports()
            .appModels(app, players: players)
            .environment(\.inputLayer, InputLayer.overlay)
            .background { WindowInput().accessibilityHidden(true) }
    }
}

/// A page above a running game, which turns with the game and keeps the system's bars away.
final class GameCoverController<Page: View>: UIHostingController<Page> {
    private let orientations: UIInterfaceOrientationMask

    init(rootView: Page, over game: UIViewController?) {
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
