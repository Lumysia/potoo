import PotooAppModel
import SwiftUI

enum QuestionStyle {
    case dialog
    case alert
}

extension View {
    /// A controller can't answer the system's dialog, so a question moves to the menu panel once
    /// one is picked up.
    func question(_ list: ChoiceList?, style: QuestionStyle = .dialog, close: @escaping () -> Void) -> some View {
        modifier(Question(list: list, style: style, close: close))
    }

    func question<Item>(_ item: Binding<Item?>, style: QuestionStyle = .dialog, _ list: (Item) -> ChoiceList) -> some View {
        question(item.wrappedValue.map(list), style: style) { item.wrappedValue = nil }
    }

    func question(isPresented: Binding<Bool>, style: QuestionStyle = .dialog, _ list: () -> ChoiceList) -> some View {
        question(isPresented.wrappedValue ? list() : nil, style: style) { isPresented.wrappedValue = false }
    }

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
