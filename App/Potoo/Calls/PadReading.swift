import GameController
import PotooAppModel
import PotooInterface

extension PadState {
    @MainActor private static var inUse: GCController? {
        GCController.current ?? GCController.controllers().first { $0.extendedGamepad != nil }
    }

    /// Whether the controller in use holds the buttons that open the in-game menu, which lead out of a game shown by someone else.
    @MainActor static func holdsOverlayChord() -> Bool {
        guard let pad = inUse?.extendedGamepad else { return false }
        let sticks = [pad.leftThumbstickButton, pad.rightThumbstickButton].compactMap(\.self)
        return switch OverlayChord.of(hasStickClicks: sticks.count == 2, hasMinus: pad.buttonOptions != nil) {
        case .stickClicks: sticks.allSatisfy(\.isPressed)
        case .minusAndPlus: pad.buttonOptions?.isPressed == true && pad.buttonMenu.isPressed
        case nil: false
        }
    }

    /// What the controller in use holds now. Nintendo's own name their buttons by what is printed on them.
    @MainActor static func held() -> PadState? {
        guard let controller = inUse, let pad = controller.extendedGamepad else { return nil }
        let isNintendo = controller.productCategory == "Switch Pro Controller" || controller.productCategory.contains("Joy-Con")
        let (right, bottom, top, left) = isNintendo ? (pad.buttonA, pad.buttonB, pad.buttonX, pad.buttonY) : (pad.buttonB, pad.buttonA, pad.buttonY, pad.buttonX)
        let inputs: [(Buttons, GCControllerButtonInput?)] = [
            (.right, right), (.bottom, bottom), (.top, top), (.left, left),
            (.leftStick, pad.leftThumbstickButton), (.rightStick, pad.rightThumbstickButton),
            (.leftShoulder, pad.leftShoulder), (.rightShoulder, pad.rightShoulder),
            (.leftTrigger, pad.leftTrigger), (.rightTrigger, pad.rightTrigger),
            (.menu, pad.buttonMenu), (.options, pad.buttonOptions),
            (.dpadLeft, pad.dpad.left), (.dpadUp, pad.dpad.up), (.dpadRight, pad.dpad.right), (.dpadDown, pad.dpad.down),
        ]
        var buttons: Buttons = []
        for (button, input) in inputs where input?.isPressed == true { buttons.insert(button) }
        return PadState(
            buttons: buttons,
            leftStick: Stick(pad.leftThumbstick.xAxis.value, pad.leftThumbstick.yAxis.value),
            rightStick: Stick(pad.rightThumbstick.xAxis.value, pad.rightThumbstick.yAxis.value)
        )
    }
}
