import PotooAppModel
import SwiftUI

extension EnvironmentValues {
    /// The layer of commands the views here belong to (`InputLayer`): a sheet's is one above what
    /// presented it.
    @Entry var inputLayer = InputLayer.window
    /// Whether the screen these views are on has a keyboard's or a controller's attention, so they
    /// show where its focus is.
    @Entry var showsInputFocus = false
}

extension View {
    /// Makes a screen answer the arrow keys, Return, Space and Escape while it has keyboard focus,
    /// and a game controller while it is the screen in front, through one handler that says
    /// whether it did something with the command. The screen takes keyboard focus when it
    /// appears, and its views read `showsInputFocus` to draw their focus. `keys` sees each key
    /// first, for keys a screen gives a meaning of its own, such as Delete.
    func inputCommands(_ perform: @escaping (InputCommand) -> Bool, keys: @escaping (KeyPress) -> KeyPress.Result = { _ in .ignored }) -> some View {
        modifier(KeyCommands(perform: perform, keys: keys))
    }

    /// Answers a game controller only, for what takes no keyboard focus of its own (the window's
    /// tabs, an alert), at `layer` or else the layer it is in. A fallback (what a whole sheet
    /// does, such as closing or confirming it) answers only after everything else in its layer.
    func controllerCommands(layer: Int? = nil, isEnabled: Bool = true, isFallback: Bool = false, _ perform: @escaping (InputCommand) -> Bool) -> some View {
        modifier(ControllerTarget(layer: layer, isEnabled: isEnabled, isFallback: isFallback, perform: perform))
    }

    /// Makes a page pushed onto a stack a controller focus group (`controllerFocusGroup`) that B
    /// goes back from, as the back button does.
    func controllerBack() -> some View {
        modifier(BackDismisses())
            .controllerFocusGroup()
    }

    /// Makes what this view presents a layer of its own above what presented it, so a controller
    /// moves nothing behind it, and B closes it as Escape does. It is a controller focus group
    /// (`controllerFocusGroup`) with a menu panel of its own (`choicePanelHost`). Every sheet's
    /// content applies it.
    func inputLayer() -> some View {
        controllerFocusGroup()
            .choicePanelHost()
            .commandLayer()
    }

    /// Makes what this view presents a layer of commands above what presented it, which B
    /// closes, for what moves its own focus, as the menu panel does.
    func commandLayer() -> some View {
        modifier(PresentedLayer())
    }
}

private struct KeyCommands: ViewModifier {
    let perform: (InputCommand) -> Bool
    let keys: (KeyPress) -> KeyPress.Result
    @FocusState private var hasFocus: Bool
    @Environment(\.controllerBar) private var bar

    func body(content: Content) -> some View {
        content
            .environment(\.showsInputFocus, (hasFocus && ControllerInput.shared.source == .keys) || ControllerInput.shared.isControllerInUse)
            .focusable()
            .focused($hasFocus)
            .focusEffectDisabled()
            .onKeyPress(phases: [.down, .repeat]) { press in
                if keys(press) == .handled {
                    usedKeys()
                    return .handled
                }
                guard press.modifiers.isEmpty, let command = Self.command(for: press.key), perform(command) else { return .ignored }
                usedKeys()
                return .handled
            }
            .defaultFocus($hasFocus, true)
            .onAppear { hasFocus = true }
            .controllerCommands(perform)
    }

    /// The keys move the page's own focus, so a controller's focus leaves the toolbar.
    private func usedKeys() {
        ControllerInput.shared.used(.keys)
        bar?.leave()
    }

    private static func command(for key: KeyEquivalent) -> InputCommand? {
        switch key {
        case .leftArrow: .move(.left)
        case .rightArrow: .move(.right)
        case .upArrow: .move(.up)
        case .downArrow: .move(.down)
        case .return, .space: .activate
        case .escape: .back
        default: nil
        }
    }
}

private struct ControllerTarget: ViewModifier {
    let layer: Int?
    let isEnabled: Bool
    let isFallback: Bool
    let perform: (InputCommand) -> Bool
    @Environment(\.inputLayer) private var inherited
    @Environment(\.appearsActive) private var appearsActive
    @Environment(\.controllerBar) private var bar
    @Environment(\.isInControllerBar) private var isInBar
    @State private var id = UUID()
    @State private var isShown = false
    @State private var handler = LatestHandler()

    func body(content: Content) -> some View {
        handler.perform = perform
        let handler = handler
        return content
            .onAppear { isShown = true }
            .onDisappear { isShown = false }
            .onChange(of: isAnswering, initial: true) { _, answering in
                if answering {
                    ControllerInput.shared.add(id, layer: layer ?? inherited, isFallback: isFallback) { handler.perform($0) }
                } else {
                    ControllerInput.shared.remove(id)
                }
            }
    }

    /// While focus is in the page's toolbar only the toolbar answers on the page; sheets and
    /// alerts above it are layers of their own.
    private var isAnswering: Bool {
        let isQuieted = bar?.quiets(layer: layer ?? inherited, isInBar: isInBar) == true
        return isShown && isEnabled && appearsActive && !isQuieted
    }
}

/// The handler a view gave with its latest update, so a command never reaches values it has
/// since replaced.
private final class LatestHandler {
    var perform: (InputCommand) -> Bool = { _ in false }
}

private struct BackDismisses: ViewModifier {
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content.controllerCommands { command in
            guard command == .back else { return false }
            dismiss()
            return true
        }
    }
}

private struct PresentedLayer: ViewModifier {
    @Environment(\.inputLayer) private var below
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content
            .controllerCommands(layer: below + 1, isFallback: true) { command in
                guard command == .back else { return false }
                dismiss()
                return true
            }
            .environment(\.inputLayer, below + 1)
    }
}
