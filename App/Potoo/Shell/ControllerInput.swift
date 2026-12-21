import GameController
import PotooAppModel
import SwiftUI

/// Reads the connected game controllers while there are any and the app is in front, and hands
/// what they say, as commands, to the screens in front (`CommandTargets`). It reads the
/// controllers' state rather than setting their handlers, since a game running in this process
/// sets those for itself.
@MainActor @Observable final class ControllerInput {
    static let shared = ControllerInput()

    /// Whether a controller has been used since one connected, so screens show where its focus is.
    private(set) var isInUse = false

    /// Whether keys can move focus: always on a Mac, and on iPhone and iPad while a hardware
    /// keyboard is connected, so touch alone never shows a focus ring.
    private(set) var hasKeyboard = ControllerInput.keyboardIsConnected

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

    private static let interval: Duration = .milliseconds(16)

    private init() {
        let center = NotificationCenter.default
        let changes: [(Notification.Name, Bool?)] = [
            (.GCControllerDidConnect, nil),
            (.GCControllerDidDisconnect, nil),
            (.GCKeyboardDidConnect, nil),
            (.GCKeyboardDidDisconnect, nil),
            (Self.didBecomeActive, true),
            (Self.didResignActive, false),
        ]
        observers = changes.map { name, active in
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { @MainActor in ControllerInput.shared.changed(active: active) }
            }
        }
        follow()
    }

    func add(_ id: UUID, layer: Int, handler: @escaping (InputCommand) -> Bool) {
        targets.add(id, layer: layer)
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

    private var answering: [UUID] {
        targets.answering(from: isGameInFront ? InputLayer.overlay : InputLayer.window)
    }

    private func follow() {
        let keyboard = Self.keyboardIsConnected
        if hasKeyboard != keyboard { hasKeyboard = keyboard }
        let pads = GCController.controllers().compactMap(\.extendedGamepad)
        if pads.isEmpty, isInUse { isInUse = false }
        let reads = !pads.isEmpty && isAppActive && !answering.isEmpty
        if reads, reading == nil {
            reader = GamepadReader()
            reading = Task { [weak self] in await self?.read() }
        } else if !reads {
            reading?.cancel()
            reading = nil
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
        if !isInUse { isInUse = true }
        for id in answering {
            if handlers[id]?(command) == true { return }
        }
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

    private static var keyboardIsConnected: Bool {
        #if os(macOS)
        true
        #else
        GCKeyboard.coalesced != nil
        #endif
    }

    #if os(macOS)
    private static let didBecomeActive = NSApplication.didBecomeActiveNotification
    private static let didResignActive = NSApplication.didResignActiveNotification
    #else
    private static let didBecomeActive = UIApplication.didBecomeActiveNotification
    private static let didResignActive = UIApplication.willResignActiveNotification
    #endif
}
