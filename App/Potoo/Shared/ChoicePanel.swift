import PotooAppModel
import SwiftUI

/// One thing to do in a menu: what a context menu shows as a button and a controller's menu
/// panel as a row, from the same value, so the two always offer the same.
struct Choice: Identifiable {
    let id: String
    let title: Text
    var systemImage: String?
    var role: ButtonRole?
    var isEnabled = true
    var shortcut: KeyEquivalent?
    /// Whether this choice is the one picked, for a choice among options: a menu shows it as a
    /// checked item and the panel with a checkmark. Nil for a choice that only does something.
    var isChecked: Bool?
    let perform: () -> Void

    var isDestructive: Bool { role == .destructive }
}

/// What a controller's menu panel shows: a title, perhaps a line under it, the choices in
/// sections and Cancel, or what stands for it (Not Now, Wait, OK). A question that ends
/// something starts on Cancel, so A never confirms it by default.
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

/// A choice as a menu button.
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
        .keyboardShortcut(choice.shortcut.map { KeyboardShortcut($0) })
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

/// Sections of choices as a menu's buttons, with a divider between sections.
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
    /// Shows a controller's menu panel over the window or the sheet these views are in.
    @Entry var showChoices: (ChoiceList) -> Void = { _ in }
}

extension View {
    /// Presents `list` as a controller's menu panel while it is set. Once the panel is gone it
    /// runs the choice made, so a choice that presents something of its own finds the way clear,
    /// and only then sets `list` to nil, so what was asked is answered before it is let go. A
    /// choice that asks a next question in the same panel (a confirmation) keeps it.
    func choicePanel(_ list: Binding<ChoiceList?>) -> some View {
        modifier(ChoicePanelPresenter(list: list))
    }

    /// Gives the views here `showChoices`, presenting each list it is given as a controller's
    /// menu panel over this view. The window and every sheet (`inputLayer`) have one.
    func choicePanelHost() -> some View {
        modifier(ChoicePanelHost())
    }

    /// Keeps `presentation` up with `question` and with what the player uses, so the question
    /// goes to the controller's panel when a controller is used and stays there once it is.
    func asking<ID: Hashable & Sendable>(_ question: ID?, in presentation: Binding<QuestionPresentation<ID>>) -> some View {
        modifier(QuestionFollower(question: question, presentation: presentation))
    }
}

extension QuestionPresentation {
    /// Whether the question shows in the controller's panel now.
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
        content.sheet(item: $shown, onDismiss: {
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

/// The panel itself: the title, then each choice as a wide row a keyboard or controller moves
/// through, Cancel last. A or Return makes the choice, B or Escape cancels.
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
