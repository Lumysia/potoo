import GameController
import PotooAppModel
import PotooInterface
import SwiftUI
#if os(iOS)
import UIKit.UIGestureRecognizerSubclass
#endif

/// Reads the connected game controllers while there are any and the app is in front, and hands
/// what they say, as commands, to the screens in front (`CommandTargets`). It reads the
/// controllers' state rather than setting their handlers, since a game running in this process
/// sets those for itself.
@MainActor @Observable final class ControllerInput {
    static let shared = ControllerInput()

    /// What the player used last: the pointer or touch, the keys, or a controller. Focus shows
    /// only while it is the keys or a controller, and goes as soon as the player clicks, scrolls
    /// or touches the screen (or moves the pointer on an iPad), as a Mac's keyboard focus does.
    private(set) var source = InputSource.pointer

    var isControllerInUse: Bool { source == .controller }

    func used(_ source: InputSource) {
        guard self.source != source else { return }
        log.note("source \(self.source)->\(source)")
        self.source = source
    }

    /// Whether a game covers the app's window, so only the in-game menu takes commands.
    @ObservationIgnored var isGameInFront = false {
        didSet { follow() }
    }

    @ObservationIgnored private var targets = CommandTargets<UUID>()
    @ObservationIgnored private var handlers: [UUID: (InputCommand) -> Bool] = [:]
    @ObservationIgnored private var reader = GamepadReader()
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var isAppActive = true
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private let log = Log("controller")

    private static let interval: Duration = .milliseconds(16)

    private init() {
        let center = NotificationCenter.default
        let changes: [(Notification.Name, Bool?)] = [
            (.GCControllerDidConnect, nil),
            (.GCControllerDidDisconnect, nil),
            (Self.didBecomeActive, true),
            (Self.didResignActive, false),
        ]
        observers = changes.map { name, active in
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { @MainActor in ControllerInput.shared.changed(active: active) }
            }
        }
        #if os(macOS)
        NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]) { event in
            MainActor.assumeIsolated { ControllerInput.shared.used(.pointer) }
            return event
        }
        #endif
        follow()
    }

    func add(_ id: UUID, layer: Int, isFallback: Bool = false, handler: @escaping (InputCommand) -> Bool) {
        targets.add(id, layer: layer, isFallback: isFallback)
        handlers[id] = handler
        follow()
    }

    func remove(_ id: UUID) {
        targets.remove(id)
        handlers[id] = nil
        follow()
    }

    private func changed(active: Bool?) {
        if let active { isAppActive = active }
        follow()
    }

    private var minimumLayer: Int {
        isGameInFront ? InputLayer.overlay : InputLayer.window
    }

    private var answering: [UUID] {
        targets.answering(from: minimumLayer)
    }

    private var layerNote: String {
        "layer=\(targets.topLayer(from: minimumLayer).map(String.init) ?? "none")"
    }

    private func follow() {
        let pads = GCController.controllers().compactMap(\.extendedGamepad)
        if pads.isEmpty, source == .controller { used(.pointer) }
        let targets = answering.count
        let reads = !pads.isEmpty && isAppActive && targets > 0
        if reads, reading == nil {
            log.note("reading pads=\(pads.count) targets=\(targets) \(layerNote)")
            reader = GamepadReader()
            reading = Task { [weak self] in await self?.read() }
        } else if !reads, let reading {
            log.note("stopped pads=\(pads.count) active=\(isAppActive) targets=\(targets)")
            reading.cancel()
            self.reading = nil
        }
    }

    private func read() async {
        while !Task.isCancelled {
            let state = Self.state(of: GCController.controllers())
            for command in reader.read(state, at: ProcessInfo.processInfo.systemUptime) {
                send(command)
            }
            try? await Task.sleep(for: Self.interval)
        }
    }

    private func send(_ command: InputCommand) {
        let from = source
        used(.controller)
        let ids = answering
        let answered = ids.firstIndex { handlers[$0]?(command) == true }
        log.note("command=\(command.logName) source=\(from) targets=\(ids.count) \(layerNote) answered=\(answered.map(String.init) ?? "none")")
    }

    private static func state(of controllers: [GCController]) -> GamepadState {
        var state = GamepadState()
        for pad in controllers.compactMap(\.extendedGamepad) {
            if state.dpadX == 0, state.dpadY == 0 {
                state.dpadX = pad.dpad.xAxis.value
                state.dpadY = pad.dpad.yAxis.value
            }
            if state.stickX == 0, state.stickY == 0 {
                state.stickX = pad.leftThumbstick.xAxis.value
                state.stickY = pad.leftThumbstick.yAxis.value
            }
            let buttons: [(GamepadButton, GCControllerButtonInput)] = [
                (.a, pad.buttonA), (.b, pad.buttonB), (.menu, pad.buttonMenu),
                (.leftShoulder, pad.leftShoulder), (.rightShoulder, pad.rightShoulder),
            ]
            for (button, input) in buttons where input.isPressed {
                state.pressed.insert(button)
            }
        }
        return state
    }

    #if os(macOS)
    private static let didBecomeActive = NSApplication.didBecomeActiveNotification
    private static let didResignActive = NSApplication.didResignActiveNotification
    #else
    private static let didBecomeActive = UIApplication.didBecomeActiveNotification
    private static let didResignActive = UIApplication.willResignActiveNotification
    #endif
}

enum InputSource {
    case pointer
    case keys
    case controller
}

private extension InputCommand {
    var logName: String {
        switch self {
        case .move(let direction): "move.\(direction)"
        case .activate: "activate"
        case .back: "back"
        case .menu: "menu"
        case .previousSection: "previousSection"
        case .nextSection: "nextSection"
        }
    }
}

#if os(iOS)
/// Sets up the window it is in for `ControllerInput`: gamepad events go to the Game Controller
/// framework only, and a touch or a pointer over the window tells `ControllerInput` the player
/// used it, without taking part in any touch (it fails at once and cancels nothing).
struct WindowInput: UIViewRepresentable {
    func makeUIView(context: Context) -> WindowView {
        let view = WindowView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: WindowView, context: Context) {}

    final class WindowView: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let window, !(window.gestureRecognizers ?? []).contains(where: { $0 is TouchWatcher }) else { return }
            let touches = TouchWatcher(target: nil, action: nil)
            touches.cancelsTouchesInView = false
            touches.delaysTouchesEnded = false
            window.addGestureRecognizer(touches)
            window.addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hovered)))
            let gamepad = GCEventInteraction()
            gamepad.handledEventTypes = .gamepad
            window.addInteraction(gamepad)
        }

        @objc private func hovered() {
            ControllerInput.shared.used(.pointer)
        }
    }

    private final class TouchWatcher: UIGestureRecognizer {
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            ControllerInput.shared.used(.pointer)
            state = .failed
        }
    }
}
#endif
