#if os(iOS)
import GameController
import PotooInterface
import TouchController

/// The buttons held on every controller, the one on the screen included.
@MainActor final class PSPInput {
    var onPadsChange: () -> Void = {}
    var isHeldBack = false {
        didSet { send() }
    }

    /// What friends hold who were given a controller while they watch.
    var guests: [Int: PadState] = [:] {
        didSet { send() }
    }

    private let engine: PPSSPPLibrary
    private var observers: [NSObjectProtocol] = []

    init(_ engine: PPSSPPLibrary) {
        self.engine = engine
    }

    var hasPad: Bool {
        GCController.controllers().contains { $0.extendedGamepad != nil && $0.productCategory != TCGameControllerProductCategoryTouchController }
    }

    func start() {
        observers = [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.changed() }
            }
        }
        listen()
    }

    func stop() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        for controller in GCController.controllers() { controller.extendedGamepad?.valueChangedHandler = nil }
    }

    private func changed() {
        listen()
        send()
        onPadsChange()
    }

    private func listen() {
        for controller in GCController.controllers() {
            controller.extendedGamepad?.valueChangedHandler = { [weak self] _, _ in
                MainActor.assumeIsolated { self?.send() }
            }
        }
    }

    private func send() {
        var held: PSPButtons = [], stick = SIMD2<Float>.zero
        for pad in isHeldBack ? [] : GCController.controllers().compactMap(\.extendedGamepad) {
            held.formUnion(Self.buttons(of: pad))
            stick += SIMD2(pad.leftThumbstick.xAxis.value, pad.leftThumbstick.yAxis.value)
        }
        for pad in isHeldBack ? [] : Array(guests.values) {
            held.formUnion(PSPButtons(pad.buttons))
            stick += SIMD2(Float(pad.leftStick.x), Float(pad.leftStick.y)) / Float(PadState.Stick.most)
        }
        engine.press(held, stick: stick.clamped(lowerBound: SIMD2(repeating: -1), upperBound: SIMD2(repeating: 1)))
    }

    private static func buttons(of pad: GCExtendedGamepad) -> PSPButtons {
        let all: [(GCControllerButtonInput?, PSPButtons)] = [
            (pad.buttonA, .cross), (pad.buttonB, .circle), (pad.buttonX, .square), (pad.buttonY, .triangle),
            (pad.leftShoulder, .leftShoulder), (pad.rightShoulder, .rightShoulder),
            (pad.buttonMenu, .start), (pad.buttonOptions, .select),
            (pad.dpad.up, .up), (pad.dpad.down, .down), (pad.dpad.left, .left), (pad.dpad.right, .right),
        ]
        return all.reduce(into: []) { held, button in
            if button.0?.isPressed == true { held.insert(button.1) }
        }
    }
}
#endif
