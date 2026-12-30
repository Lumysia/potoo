#if os(iOS)
import PotooInterface
import QuartzCore
import UIKit

final class PSPScreen: UIViewController {
    private static let shape = CGSize(width: 480, height: 272)

    var onMenu: () -> Void = {}

    private let engine: PPSSPPLibrary
    private let input: PSPInput
    private let game = PictureView()
    private let controls = PSPTouchControls()
    private lazy var menu = UIButton(configuration: .glass(), primaryAction: UIAction(image: UIImage(systemName: "ellipsis")) { [weak self] _ in self?.onMenu() })
    private var isHeldBack = false

    init(_ engine: PPSSPPLibrary) {
        self.engine = engine
        input = PSPInput(engine)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    var picture: CAMetalLayer { game.picture }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { input.hasPad }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        menu.accessibilityLabel = Bundle.main.localizedString(forKey: "Menu", value: "Menu", table: "RegisteredText")
        menu.translatesAutoresizingMaskIntoConstraints = false
        controls.frame = view.bounds
        controls.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        for part in [game, controls, menu] { view.addSubview(part) }
        NSLayoutConstraint.activate([
            menu.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            menu.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -8),
            menu.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
            menu.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
        input.onPadsChange = { [weak self] in self?.showControls() }
        input.start()
        showControls()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let room = view.bounds, scale = min(room.width / Self.shape.width, room.height / Self.shape.height)
        let size = CGSize(width: Self.shape.width * scale, height: Self.shape.height * scale)
        let top = room.height > room.width ? view.safeAreaInsets.top + 60 : (room.height - size.height) / 2
        game.frame = CGRect(origin: CGPoint(x: (room.width - size.width) / 2, y: top), size: size)
        game.layoutIfNeeded()
        let pixels = game.picture.contentsScale
        engine.resize(CGSize(width: size.width * pixels, height: size.height * pixels))
    }

    func holdInput(_ hold: Bool) {
        isHeldBack = hold
        input.isHeldBack = hold
        showControls()
    }

    func guest(_ number: Int, holds pad: PadState?) { input.guests[number] = pad }

    func rest() {
        isHeldBack = true
        input.stop()
        showControls()
    }

    private func showControls() {
        controls.isShown = !isHeldBack && !input.hasPad
        setNeedsUpdateOfHomeIndicatorAutoHidden()
    }
}

private final class PictureView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }

    var picture: CAMetalLayer { layer as! CAMetalLayer }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if let window { picture.contentsScale = window.screen.nativeScale }
    }
}
#endif
