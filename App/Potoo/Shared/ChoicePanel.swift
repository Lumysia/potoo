import PotooAppModel
import SwiftUI

struct Choice: Identifiable {
    let id: String
    let title: Text
    var systemImage: String?
    var role: ButtonRole?
    var isEnabled = true
    var shortcut: KeyEquivalent?
    var isChecked: Bool?
    var isDefault = false
    let perform: () -> Void

    var isDestructive: Bool { role == .destructive }
}

struct ChoiceList: Identifiable {
    let id: String
    let title: Text
    var message: Text?
    let sections: [[Choice]]
    var startsOnCancel = false
    var cancelTitle = Text("Cancel")

    init(id: String, title: Text, message: Text? = nil, sections: [[Choice]], startsOnCancel: Bool = false, cancelTitle: Text = Text("Cancel")) {
        self.id = id
        self.title = title
        self.message = message
        self.sections = sections
        self.startsOnCancel = startsOnCancel
        self.cancelTitle = cancelTitle
    }

    init(id: String, title: Text, message: Text? = nil, choices: [Choice], startsOnCancel: Bool = false, cancelTitle: Text = Text("Cancel")) {
        self.init(id: id, title: title, message: message, sections: [choices], startsOnCancel: startsOnCancel, cancelTitle: cancelTitle)
    }

    var choices: [Choice] { sections.flatMap(\.self) }
}

struct ChoiceButton: View {
    let choice: Choice

    var body: some View {
        Group {
            if let isChecked = choice.isChecked {
                Toggle(isOn: Binding(get: { isChecked }, set: { _ in choice.perform() })) { label }
            } else {
                Button(role: choice.role, action: choice.perform) { label }
            }
        }
        .disabled(!choice.isEnabled)
        .keyboardShortcut(choice.isDefault ? .defaultAction : choice.shortcut.map { KeyboardShortcut($0) })
    }

    @ViewBuilder
    private var label: some View {
        if let systemImage = choice.systemImage {
            Label { choice.title } icon: { Image(systemName: systemImage) }
        } else {
            choice.title
        }
    }
}

struct ChoiceMenu: View {
    let sections: [[Choice]]

    var body: some View {
        ForEach(Array(sections.enumerated()), id: \.offset) { index, section in
            if index > 0 { Divider() }
            ForEach(section) { ChoiceButton(choice: $0) }
        }
    }
}

extension EnvironmentValues {
    @Entry var showChoices: (ChoiceList) -> Void = { _ in }
}

extension View {
    func choicePanel(_ list: Binding<ChoiceList?>) -> some View {
        modifier(ChoicePanelPresenter(list: list))
    }

    func choicePanelHost() -> some View {
        modifier(ChoicePanelHost())
    }

    func asking<ID: Hashable & Sendable>(_ question: ID?, in presentation: Binding<QuestionPresentation<ID>>) -> some View {
        modifier(QuestionFollower(question: question, presentation: presentation))
    }
}

extension QuestionPresentation {
    @MainActor func usesPanel(for question: ID?) -> Bool {
        usesPanel(for: question, controllerInUse: ControllerInput.shared.isControllerInUse)
    }
}

private struct QuestionFollower<ID: Hashable & Sendable>: ViewModifier {
    let question: ID?
    @Binding var presentation: QuestionPresentation<ID>

    func body(content: Content) -> some View {
        content
            .onChange(of: question, initial: true) { follow() }
            .onChange(of: ControllerInput.shared.isControllerInUse) { follow() }
    }

    private func follow() {
        presentation.update(question: question, controllerInUse: ControllerInput.shared.isControllerInUse)
    }
}

private struct ChoicePanelHost: ViewModifier {
    @State private var list: ChoiceList?

    func body(content: Content) -> some View {
        content
            .choicePanel($list)
            .environment(\.showChoices) { list = $0 }
    }
}

private struct ChoicePanelPresenter: ViewModifier {
    @Binding var list: ChoiceList?
    @State private var shown: ChoiceList?
    @State private var chosen: Choice?

    func body(content: Content) -> some View {
        content.presentsSheet(item: $shown, onDismiss: {
            let answered = list?.id
            let choice = chosen
            chosen = nil
            choice?.perform()
            if list?.id == answered { list = nil }
        }) { list in
            ChoicePanel(list: list) { choice in
                chosen = choice
                shown = nil
            }
            .commandLayer()
            #if os(iOS)
            .presentationDetents([.medium, .large])
            #else
            .frame(width: 340)
            .presentationSizing(.fitted)
            #endif
        }
        .onChange(of: list?.id, initial: true) {
            shown = list
        }
    }
}

private struct ChoicePanel: View {
    let list: ChoiceList
    let choose: (Choice?) -> Void
    @State private var focused: String?

    private static let cancel = "cancel"

    private var reachable: [String] {
        list.choices.filter(\.isEnabled).map(\.id) + [Self.cancel]
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                VStack(spacing: 4) {
                    list.title
                        .font(.headline)
                        .lineLimit(3)
                    if let message = list.message {
                        message
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 8)
                ForEach(Array(list.sections.enumerated()), id: \.offset) { index, section in
                    ForEach(section) { choice in
                        row(choice.id, title: choice.title, systemImage: choice.systemImage, role: choice.role, isChecked: choice.isChecked == true) { choose(choice) }
                            .disabled(!choice.isEnabled)
                    }
                    .padding(.top, index > 0 ? 8 : 0)
                }
                row(Self.cancel, title: list.cancelTitle, systemImage: nil, role: .cancel, isChecked: false) { choose(nil) }
                    .padding(.top, 8)
            }
            .labelReservedIconWidth(24)
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            #if os(macOS)
            .controlSize(.extraLarge)
            #else
            .controlSize(.large)
            #endif
            .padding(20)
        }
        .scrollBounceBehavior(.basedOnSize)
        .inputCommands(handle)
        .onAppear {
            focused = list.startsOnCancel ? Self.cancel : reachable.first
        }
    }

    @ViewBuilder
    private func row(_ id: String, title: Text, systemImage: String?, role: ButtonRole?, isChecked: Bool, action: @escaping () -> Void) -> some View {
        let button = Button(role: role, action: action) {
            HStack {
                Group {
                    if let systemImage {
                        Label { title } icon: { Image(systemName: systemImage) }
                    } else {
                        title
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if isChecked {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                }
            }
        }
        .accessibilityAddTraits(isChecked ? .isSelected : [])
        .inputFocus(focused == id, .ring(.capsule))
        if role == .destructive {
            button.tint(Theme.destructive)
        } else {
            button
        }
    }

    private func handle(_ command: InputCommand) -> Bool {
        switch command {
        case .move(let direction):
            guard direction == .up || direction == .down else { return false }
            focused = GridSelection.moved(from: focused, direction, columns: 1, sections: [reachable])
            return true
        case .activate:
            if focused == Self.cancel {
                choose(nil)
            } else if let choice = list.choices.first(where: { $0.id == focused && $0.isEnabled }) {
                choose(choice)
            } else {
                return false
            }
            return true
        case .back:
            choose(nil)
            return true
        default:
            return false
        }
    }
}
