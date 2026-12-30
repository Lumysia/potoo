#if os(iOS)
import MetalKit
import TouchController
import UIKit

/// The console's buttons on the screen, drawn over the game by the system's touch controller.
final class PSPTouchControls: MTKView, MTKViewDelegate {
    private struct Button {
        var label: TCControlLabel
        var symbol: String
        var anchor: TCControlLayoutAnchor
        var offset: CGPoint
        var size = CGSize(width: 56, height: 56)
        var shape = TCControlContents.ButtonShape.circle
    }

    private static let aboveTheShoulders: CGFloat = -306
    private static let fading: TimeInterval = 1
    private static let wide = CGSize(width: 76, height: 40), small = CGSize(width: 44, height: 44)
    private static let buttons = [
        Button(label: .buttonY, symbol: "triangle", anchor: .bottomRight, offset: CGPoint(x: -108, y: -196)),
        Button(label: .buttonB, symbol: "circle", anchor: .bottomRight, offset: CGPoint(x: -48, y: -136)),
        Button(label: .buttonA, symbol: "xmark", anchor: .bottomRight, offset: CGPoint(x: -108, y: -76)),
        Button(label: .buttonX, symbol: "square", anchor: .bottomRight, offset: CGPoint(x: -168, y: -136)),
        Button(label: .buttonLeftShoulder, symbol: "l.button.roundedbottom.horizontal", anchor: .bottomLeft, offset: CGPoint(x: 58, y: -286), size: wide, shape: .rect),
        Button(label: .buttonRightShoulder, symbol: "r.button.roundedbottom.horizontal", anchor: .bottomRight, offset: CGPoint(x: -58, y: -286), size: wide, shape: .rect),
        Button(label: .buttonOptions, symbol: "rectangle.on.rectangle", anchor: .bottomCenter, offset: CGPoint(x: -34, y: -30), size: small),
        Button(label: .buttonMenu, symbol: "play", anchor: .bottomCenter, offset: CGPoint(x: 34, y: -30), size: small),
    ]

    private var controls: TCTouchController?
    private var queue: (any MTLCommandQueue)?
    private var touching = 0
    private var laid: (size: CGSize, insets: UIEdgeInsets)?
    private var resting: Task<Void, Never>?

    init() {
        let device = MTLCreateSystemDefaultDevice()
        super.init(frame: .zero, device: device)
        queue = device?.makeCommandQueue()
        isOpaque = false
        backgroundColor = .clear
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        isMultipleTouchEnabled = true
        delegate = self
        if TCTouchController.isSupported { controls = TCTouchController(descriptor: TCTouchControllerDescriptor(mtkView: self)) }
    }

    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }

    var isShown = false {
        didSet {
            guard isShown != oldValue else { return }
            isHidden = !isShown
            if isShown { controls?.connect() } else { controls?.disconnect() }
            wake()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, laid?.size != bounds.size || laid?.insets != safeAreaInsets else { return }
        laid = (bounds.size, safeAreaInsets)
        lay()
    }

    private func lay() {
        guard let controls else { return }
        controls.size = bounds.size
        controls.drawableSize = drawableSize
        controls.removeAllControls()
        for button in Self.buttons {
            let made = TCButtonDescriptor()
            made.label = button.label
            made.anchor = button.anchor
            made.offset = inset(button.offset, from: button.anchor)
            made.size = button.size
            made.colliderShape = button.shape == .circle ? .circle : .rect
            made.contents = .buttonContents(forSystemImageNamed: button.symbol, size: button.size, shape: button.shape, controller: controls)
            controls.addButton(descriptor: made)
        }
        layPad(controls)
        layStick(controls)
        wake()
    }

    private func layPad(_ controls: TCTouchController) {
        let pad = TCDirectionPadDescriptor(), size = CGSize(width: 44, height: 44)
        pad.compositeLabel = .directionPad
        pad.anchor = .bottomLeft
        pad.offset = inset(CGPoint(x: 88, y: -196), from: .bottomLeft)
        pad.size = CGSize(width: 128, height: 128)
        pad.isRadial = true
        pad.isDigital = true
        let part = { TCControlContents.directionPadContents(label: .directionPad, size: size, style: .pentagon, direction: $0, controller: controls) }
        (pad.upContents, pad.downContents, pad.leftContents, pad.rightContents) = (part(.up), part(.down), part(.left), part(.right))
        controls.addDirectionPad(descriptor: pad)
    }

    private func layStick(_ controls: TCTouchController) {
        let stick = TCThumbstickDescriptor()
        stick.label = .leftThumbstick
        stick.anchor = .bottomLeft
        stick.offset = inset(CGPoint(x: 148, y: -66), from: .bottomLeft)
        stick.size = CGSize(width: 96, height: 96)
        stick.stickSize = CGSize(width: 48, height: 48)
        stick.backgroundContents = .thumbstickStickBackgroundContents(size: stick.size, controller: controls)
        stick.stickContents = .thumbstickStickContents(size: stick.stickSize, controller: controls)
        controls.addThumbstick(descriptor: stick)
    }

    private func inset(_ offset: CGPoint, from anchor: TCControlLayoutAnchor) -> CGPoint {
        var place = CGPoint(x: offset.x, y: offset.y - safeAreaInsets.bottom)
        if anchor == .bottomCenter, bounds.height > bounds.width { place.y += Self.aboveTheShoulders }
        if anchor == .bottomLeft { place.x += safeAreaInsets.left }
        if anchor == .bottomRight { place.x -= safeAreaInsets.right }
        return place
    }

    /// Draws while something moves, and a moment longer for the light on a button to fade.
    private func wake() {
        resting?.cancel()
        isPaused = !isShown
        guard isShown, touching == 0 else { return }
        resting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.fading))
            if !Task.isCancelled { self?.isPaused = true }
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        touching += touches.count
        for touch in touches { _ = controls?.handleTouchBegan(at: touch.location(in: self), index: touch.hash) }
        wake()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches { _ = controls?.handleTouchMoved(at: touch.location(in: self), index: touch.hash) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        touching = max(0, touching - touches.count)
        for touch in touches { _ = controls?.handleTouchEnded(at: touch.location(in: self), index: touch.hash) }
        wake()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { touchesEnded(touches, with: event) }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { controls?.drawableSize = size }

    func draw(in view: MTKView) {
        guard let controls, let pass = currentRenderPassDescriptor, let buffer = queue?.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        controls.render(using: encoder)
        encoder.endEncoding()
        currentDrawable.map(buffer.present)
        buffer.commit()
    }
}
#endif
