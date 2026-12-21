import PotooAppModel
import SwiftUI

extension EnvironmentValues {
    /// Whether the buttons here are the default of their sheet or page: Return presses them, and
    /// so does A on a game controller when nothing else there takes A.
    @Entry var isDefaultButton = false
    /// The group of buttons and rows a game controller moves through that the views here are in.
    @Entry var controllerFocus: ControllerFocusGroup?
    /// The item of that group the views here make up, for a button inside it to say what A does.
    @Entry var controllerFocusItem: AnyHashable?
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

    /// Makes the buttons and rows marked with `controllerFocus` inside this view a group a game
    /// controller moves through: the d-pad or the stick goes to the nearest one that way, A
    /// presses it, and the page scrolls to keep it in view. A keyboard keeps the platform's own
    /// focus and default buttons. Focus starts on the default item, else the first.
    func controllerFocusGroup() -> some View {
        modifier(FocusGroupOwner())
    }

    /// One stop of the controller focus group around it, ringed while focus is on it. A presses
    /// it by running `action`, or an `AsyncButton` inside it presses itself. A button in a bar
    /// (a sheet's Cancel or Done) is reached by moving to it, and focus never starts there.
    func controllerFocus(_ id: some Hashable, isDefault: Bool = false, isInBar: Bool = false, shape: FocusRingShape = .rounded(12), action: (() -> Void)? = nil) -> some View {
        modifier(FocusItem(id: AnyHashable(id), isDefault: isDefault, isInBar: isInBar, shape: shape, action: action))
    }
}

/// The controller focus of a page (`FocusLayout`), with what A does on each of its items.
@MainActor @Observable final class ControllerFocusGroup {
    private(set) var focused: AnyHashable?

    @ObservationIgnored private var layout = FocusLayout<AnyHashable>()
    @ObservationIgnored private var actions: [AnyHashable: () -> Void] = [:]

    func add(_ id: AnyHashable, isDefault: Bool, isInBar: Bool, isEnabled: Bool) {
        change { $0.add(id, isDefault: isDefault, isInBar: isInBar, isEnabled: isEnabled) }
    }

    func setAction(_ id: AnyHashable, _ action: @escaping () -> Void) {
        actions[id] = action
    }

    func setEnabled(_ id: AnyHashable, _ isEnabled: Bool) {
        change { $0.setEnabled(id, isEnabled) }
    }

    func setFrame(_ id: AnyHashable, _ frame: CGRect) {
        change { $0.setFrame(id, frame) }
    }

    func remove(_ id: AnyHashable) {
        change { $0.remove(id) }
    }

    func handle(_ command: InputCommand) -> Bool {
        switch command {
        case .move(let direction):
            var moved = false
            change { moved = $0.move(direction) }
            return moved
        case .activate:
            guard let pressable = layout.pressable, let action = actions[pressable] else { return false }
            action()
            return true
        default:
            return false
        }
    }

    private func change(_ update: (inout FocusLayout<AnyHashable>) -> Void) {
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

private struct FocusItem: ViewModifier {
    let id: AnyHashable
    let isDefault: Bool
    let isInBar: Bool
    let shape: FocusRingShape
    let action: (() -> Void)?
    @Environment(\.controllerFocus) private var group
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        if let action { group?.setAction(id, action) }
        return Group {
            if let group {
                item(content, in: group)
            } else {
                content
            }
        }
    }

    private func item(_ content: Content, in group: ControllerFocusGroup) -> some View {
        content
            .environment(\.controllerFocusItem, id)
            .inputFocus(group.focused == id, .ring(shape))
            .id(id)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { group.setFrame(id, $0) }
            .onAppear { group.add(id, isDefault: isDefault, isInBar: isInBar, isEnabled: isEnabled) }
            .onChange(of: isEnabled) { group.setEnabled(id, isEnabled) }
            .onDisappear { group.remove(id) }
    }
}
