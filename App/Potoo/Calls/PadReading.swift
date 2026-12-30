import GameController
import PotooInterface

extension PadState {
    /// What the controller in use holds now. Nintendo's own name their buttons by what is printed on them.
    @MainActor static func held() -> PadState? {
        guard let controller = GCController.current ?? GCController.controllers().first(where: { $0.extendedGamepad != nil }), let pad = controller.extendedGamepad else { return nil }
        let isNintendo = controller.productCategory.hasPrefix("Switch") || controller.productCategory.hasPrefix("Nintendo")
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
