import PotooAppModel
import SwiftUI

extension EnvironmentValues {
    @Entry var inputLayer = InputLayer.window
    @Entry var showsInputFocus = false
    @Entry var isInTab = false
}

extension View {
    func inputCommands(_ perform: @escaping (InputCommand) -> Bool, keys: @escaping (KeyPress) -> KeyPress.Result = { _ in .ignored }) -> some View {
        modifier(KeyCommands(perform: perform, keys: keys))
    }

    func controllerCommands(layer: Int? = nil, isEnabled: Bool = true, isFallback: Bool = false, isLast: Bool = false, _ perform: @escaping (InputCommand) -> Bool) -> some View {
        modifier(ControllerTarget(layer: layer, isEnabled: isEnabled, isFallback: isFallback, isLast: isLast, perform: perform))
    }

    func controllerBack() -> some View {
        modifier(BackDismisses())
            .controllerFocusGroup()
            .pageBar()
    }

    func inputLayer() -> some View {
        controllerFocusGroup()
            .choicePanelHost()
            .commandLayer()
    }

    func commandLayer() -> some View {
        modifier(PresentedLayer())
    }
}

private struct KeyCommands: ViewModifier {
    let perform: (InputCommand) -> Bool
    let keys: (KeyPress) -> KeyPress.Result
    @FocusState private var hasFocus: Bool
    @Environment(\.controllerRegions) private var regions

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

    private func usedKeys() {
        ControllerInput.shared.used(.keys)
        regions.leave()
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
    let isLast: Bool
    let perform: (InputCommand) -> Bool
    @Environment(\.inputLayer) private var inherited
    @Environment(\.appearsActive) private var appearsActive
    @Environment(\.controllerRegions) private var regions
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
                    ControllerInput.shared.add(id, layer: layer ?? inherited, isFallback: isFallback, isLast: isLast) { handler.perform($0) }
                } else {
                    ControllerInput.shared.remove(id)
                }
            }
    }

    private var isAnswering: Bool {
        isShown && isEnabled && appearsActive && !regions.quiets(layer: layer ?? inherited)
    }
}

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
