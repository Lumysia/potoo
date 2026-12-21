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
    let perform: () -> Void

    var isDestructive: Bool { role == .destructive }
}

/// What a controller's menu panel shows: a title, perhaps a line under it, the choices and
/// Cancel, or what stands for it (Not Now, Wait). A question that ends something starts on
/// Cancel, so A never confirms it by default.
struct ChoiceList: Identifiable {
    let id: String
    let title: Text
    var message: Text?
    let choices: [Choice]
    var startsOnCancel = false
    var cancelTitle = Text("Cancel")
}

/// A choice as a menu button.
struct ChoiceButton: View {
    let choice: Choice

    var body: some View {
        Button(role: choice.role, action: choice.perform) {
            if let systemImage = choice.systemImage {
                Label { choice.title } icon: { Image(systemName: systemImage) }
            } else {
                choice.title
            }
        }
        .disabled(!choice.isEnabled)
        .keyboardShortcut(choice.shortcut.map { KeyboardShortcut($0) })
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
    /// Shows a controller's menu panel over the window.
    @Entry var showChoices: (ChoiceList) -> Void = { _ in }
}

extension View {
    /// Presents `list` as a controller's menu panel while it is set. Once the panel is gone it
    /// runs the choice made, so a choice that presents something of its own finds the way clear,
    /// and only then sets `list` to nil, so what was asked is answered before it is let go.
    func choicePanel(_ list: Binding<ChoiceList?>) -> some View {
        modifier(ChoicePanelPresenter(list: list))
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

private struct ChoicePanelPresenter: ViewModifier {
    @Binding var list: ChoiceList?
    @State private var shown: ChoiceList?
    @State private var chosen: Choice?

    func body(content: Content) -> some View {
        content.sheet(item: $shown, onDismiss: {
            let choice = chosen
            chosen = nil
            choice?.perform()
            list = nil
        }) { list in
            ChoicePanel(list: list) { choice in
                chosen = choice
                shown = nil
            }
            .inputLayer()
            #if os(iOS)
            .presentationDetents([.medium, .large])
            #else
            .frame(width: 340)
            .fixedSize(horizontal: false, vertical: true)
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
                ForEach(list.choices) { choice in
                    row(choice.id, title: choice.title, systemImage: choice.systemImage, isDestructive: choice.isDestructive) { choose(choice) }
                        .disabled(!choice.isEnabled)
                }
                row(Self.cancel, title: list.cancelTitle, systemImage: nil, isDestructive: false) { choose(nil) }
                    .padding(.top, 8)
            }
            .padding(20)
        }
        .scrollBounceBehavior(.basedOnSize)
        .inputCommands(handle)
        .onAppear {
            focused = list.startsOnCancel ? Self.cancel : reachable.first
        }
    }

    private func row(_ id: String, title: Text, systemImage: String?, isDestructive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .frame(width: 24)
                }
                title
                Spacer(minLength: 0)
            }
            .font(.body.weight(.medium))
            .foregroundStyle(isDestructive ? AnyShapeStyle(Theme.destructive) : AnyShapeStyle(.primary))
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(.fill.tertiary, in: .rect(cornerRadius: 14, style: .continuous))
            .contentShape(.rect(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .inputFocus(focused == id, .ring(.rounded(14)))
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
