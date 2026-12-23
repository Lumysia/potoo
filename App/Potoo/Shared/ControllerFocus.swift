import PotooAppModel
import SwiftUI

extension EnvironmentValues {
    /// Whether the buttons here are the default of their sheet or page: Return presses them, and
    /// so does A on a game controller when nothing else there takes A.
    @Entry var isDefaultButton = false
    /// The group of stops a game controller moves through that the views here are in.
    @Entry var controllerFocus: ControllerFocusGroup?
    /// Whether the stop the views here make up has the controller's focus, so an `AsyncButton`
    /// inside it answers A.
    @Entry var hasControllerFocus = false
    /// What a controller's Menu button opens on the stops here: the choices of their context menu.
    @Entry var controllerMenu: ChoiceList?
}

extension View {
    /// Makes this button its sheet's or page's default: Return presses it, as on any default
    /// button, and an `AsyncButton` is pressed by A on a controller too.
    func defaultButton() -> some View {
        keyboardShortcut(.defaultAction)
            .environment(\.isDefaultButton, true)
    }

    /// Makes this plain button its sheet's or page's default, pressed by Return and by A on a
    /// controller, which runs `press`. A `disabled` applied after it turns both off.
    func defaultButton(_ press: @escaping () -> Void) -> some View {
        modifier(DefaultPress(press: press))
    }

    /// Makes the stops marked with `controllerFocus` inside this view a group a game controller
    /// moves through: the d-pad or the stick goes to the nearest one that way, the stop in focus
    /// answers the controller first, and the page scrolls to keep it in view. Every toggle inside
    /// is a stop that A turns on or off. A keyboard keeps the platform's own focus and default
    /// buttons. Every sheet (`inputLayer`) and every page pushed onto a stack (`controllerBack`)
    /// is a group already.
    func controllerFocusGroup() -> some View {
        modifier(FocusGroupOwner())
    }

    /// One stop of the controller focus group around it, ringed while focus is on it. While it
    /// has focus, `answer` gets the controller's commands first and says whether it did
    /// something with one; a move it leaves goes to the next stop that way, and Menu opens the
    /// stop's `controllerMenu`, even while the stop is off. An `AsyncButton` inside presses itself
    /// with A. A button in a bar (a sheet's Cancel or Done) is reached by moving to it, and
    /// focus never starts there.
    func controllerFocus(isDefault: Bool = false, isInBar: Bool = false, shape: FocusRingShape = .rounded(12), answer: @escaping (InputCommand) -> Bool = { _ in false }) -> some View {
        modifier(FocusStop(isDefault: isDefault, isInBar: isInBar, shape: shape, answer: answer))
    }

    /// A stop that A presses by running `action`.
    func controllerFocus(isDefault: Bool = false, isInBar: Bool = false, shape: FocusRingShape = .rounded(12), action: @escaping () -> Void) -> some View {
        controllerFocus(isDefault: isDefault, isInBar: isInBar, shape: shape) { command in
            guard command == .activate else { return false }
            action()
            return true
        }
    }
}

/// The controller focus of a page (`FocusLayout`): which of its stops has focus.
@MainActor @Observable final class ControllerFocusGroup {
    private(set) var focused: UUID?

    @ObservationIgnored private var layout = FocusLayout<UUID>()

    func add(_ id: UUID, isDefault: Bool, isInBar: Bool, isEnabled: Bool) {
        change { $0.add(id, isDefault: isDefault, isInBar: isInBar, isEnabled: isEnabled) }
    }

    func setEnabled(_ id: UUID, _ isEnabled: Bool) {
        change { $0.setEnabled(id, isEnabled) }
    }

    func setFrame(_ id: UUID, _ frame: CGRect) {
        change { $0.setFrame(id, frame) }
    }

    func remove(_ id: UUID) {
        change { $0.remove(id) }
    }

    func handle(_ command: InputCommand) -> Bool {
        guard case .move(let direction) = command else { return false }
        var moved = false
        change { moved = $0.move(direction) }
        return moved
    }

    private func change(_ update: (inout FocusLayout<UUID>) -> Void) {
        update(&layout)
        if focused != layout.focused { focused = layout.focused }
    }
}

private struct DefaultPress: ViewModifier {
    let press: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .keyboardShortcut(.defaultAction)
            .controllerCommands(isEnabled: isEnabled, isFallback: true) { command in
                guard command == .activate else { return false }
                press()
                return true
            }
    }
}

private struct FocusGroupOwner: ViewModifier {
    @State private var group = ControllerFocusGroup()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        ScrollViewReader { reader in
            content
                .toggleStyle(ControllerToggleStyle())
                .environment(\.controllerFocus, group)
                .environment(\.showsInputFocus, ControllerInput.shared.isControllerInUse)
                .controllerCommands { group.handle($0) }
                .onChange(of: group.focused) { _, focused in
                    guard let focused, ControllerInput.shared.isControllerInUse else { return }
                    withAnimation(reduceMotion ? nil : .smooth) { reader.scrollTo(focused) }
                }
        }
    }
}

private struct FocusStop: ViewModifier {
    let isDefault: Bool
    let isInBar: Bool
    let shape: FocusRingShape
    let answer: (InputCommand) -> Bool
    @State private var id = UUID()
    @Environment(\.controllerFocus) private var group
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controllerMenu) private var menu
    @Environment(\.showChoices) private var showChoices

    func body(content: Content) -> some View {
        if let group {
            let isFocused = group.focused == id
            content
                .environment(\.hasControllerFocus, isFocused)
                .inputFocus(isFocused, .ring(shape))
                .id(id)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { group.setFrame(id, $0) }
                .onAppear { group.add(id, isDefault: isDefault, isInBar: isInBar, isEnabled: isReachable) }
                .onChange(of: isReachable) { group.setEnabled(id, isReachable) }
                .onDisappear { group.remove(id) }
                .controllerCommands(isEnabled: isFocused && isReachable) { command in
                    if isEnabled, answer(command) { return true }
                    guard command == .menu, let menu else { return false }
                    showChoices(menu)
                    return true
                }
        } else {
            content
        }
    }

    /// A stop that is off stays reachable while it has a menu, so its actions (a mod's Delete)
    /// still are.
    private var isReachable: Bool { isEnabled || menu != nil }
}

/// A toggle as it is drawn anyway, made a stop that A turns on or off.
private struct ControllerToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        let isOn = configuration.$isOn
        Toggle(configuration)
            .controllerFocus { isOn.wrappedValue.toggle() }
    }
}
