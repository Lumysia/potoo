import PotooAppModel
import SwiftUI

/// How a question shows while no controller is in use: the system's confirmation dialog, which
/// offers a choice, or its alert, which tells something and offers a way on.
enum QuestionStyle {
    case dialog
    case alert
}

extension View {
    /// Asks `list` while it is set, in the system's dialog or alert, or in the controller's menu
    /// panel while a controller is in use, since a controller can't answer the system's. Both
    /// show the same choices and the same Cancel (`cancelTitle`). A question the player picks a
    /// controller up during moves to the panel rather than closing. Once it is answered or
    /// cancelled, the choice runs and `close` lets the question go.
    func question(_ list: ChoiceList?, style: QuestionStyle = .dialog, close: @escaping () -> Void) -> some View {
        modifier(Question(list: list, style: style, close: close))
    }

    /// Asks the question `list` makes of the value `item` holds while it holds one, and sets it
    /// back to nil once the question is answered or cancelled.
    func question<Item>(_ item: Binding<Item?>, style: QuestionStyle = .dialog, _ list: (Item) -> ChoiceList) -> some View {
        question(item.wrappedValue.map(list), style: style) { item.wrappedValue = nil }
    }

    /// Asks the question `list` while `isPresented` is on, and turns it off once the question is
    /// answered or cancelled.
    func question(isPresented: Binding<Bool>, style: QuestionStyle = .dialog, _ list: () -> ChoiceList) -> some View {
        question(isPresented.wrappedValue ? list() : nil, style: style) { isPresented.wrappedValue = false }
    }

    /// Keeps a controller from reaching past a system alert or dialog while `isShown`, which it
    /// can't answer itself, and lets its B cancel it through `close`.
    func controllerCancels(while isShown: Bool, close: @escaping () -> Void) -> some View {
        controllerCommands(layer: InputLayer.alert, isEnabled: isShown) { command in
            if command == .back { close() }
            return true
        }
    }
}

private struct Question: ViewModifier {
    let list: ChoiceList?
    let style: QuestionStyle
    let close: () -> Void
    @State private var presentation = QuestionPresentation<String>()

    private var usesPanel: Bool { presentation.usesPanel(for: list?.id) }

    private var isSystemShown: Binding<Bool> {
        Binding(get: { list != nil && !usesPanel }, set: { shown in
            if !shown, !usesPanel { close() }
        })
    }

    func body(content: Content) -> some View {
        Group {
            switch style {
            case .dialog:
                content.confirmationDialog(list?.title ?? Text(verbatim: ""), isPresented: isSystemShown, titleVisibility: .visible, presenting: list) { list in
                    actions(list)
                } message: { list in
                    list.message
                }
            case .alert:
                content.alert(list?.title ?? Text(verbatim: ""), isPresented: isSystemShown, presenting: list) { list in
                    actions(list)
                } message: { list in
                    list.message
                }
            }
        }
        .choicePanel(Binding(get: { usesPanel ? list : nil }, set: { if $0 == nil { close() } }))
        .controllerCancels(while: list != nil && !usesPanel, close: close)
        .asking(list?.id, in: $presentation)
    }

    @ViewBuilder
    private func actions(_ list: ChoiceList) -> some View {
        ForEach(list.choices) { ChoiceButton(choice: $0) }
        Button(role: .cancel) {} label: { list.cancelTitle }
    }
}
