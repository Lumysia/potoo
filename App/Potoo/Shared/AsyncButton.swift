import PotooAppModel
import SwiftUI

/// A button whose action takes a while. From the tap until the action returns, it shows a
/// spinner beside its label and is disabled, and so is every other action in the same busy scope
/// (`busyScope()`), so nothing is started twice or raced by a competing action. A game
/// controller's A presses it the same way where it is the default button (`defaultButton()`)
/// or a stop of a controller focus group (`controllerFocus`).
struct AsyncButton<Content: View>: View {
    private let role: ButtonRole?
    private let action: () async -> Void
    private let content: Content
    @Environment(BusyScope.self) private var scope: BusyScope?
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isDefaultButton) private var isDefault
    @Environment(\.hasControllerFocus) private var hasFocus
    @State private var isRunning = false

    init(role: ButtonRole? = nil, action: @escaping () async -> Void, @ViewBuilder label: () -> Content) {
        self.role = role
        self.action = action
        content = label()
    }

    var body: some View {
        Button(role: role, action: press) {
            ProgressLabel(isRunning: isRunning) { content }
        }
        .disabled(isRunning || (scope?.isBusy ?? false))
        .controllerCommands(isEnabled: hasFocus && isEnabled && !isRunning) { pressOnA($0) }
        .controllerCommands(isEnabled: isDefault && isEnabled && !isRunning, isFallback: true) { pressOnA($0) }
    }

    private func pressOnA(_ command: InputCommand) -> Bool {
        guard command == .activate else { return false }
        press()
        return true
    }

    private func press() {
        let scope = scope
        guard !isRunning, !(scope?.isBusy ?? false) else { return }
        isRunning = true
        scope?.begin()
        Task {
            await action()
            isRunning = false
            scope?.end()
        }
    }
}

extension AsyncButton where Content == Text {
    init(_ title: LocalizedStringKey, role: ButtonRole? = nil, action: @escaping () async -> Void) {
        self.init(role: role, action: action) { Text(title) }
    }
}

extension AsyncButton where Content == Label<Text, Image> {
    init(_ title: LocalizedStringKey, systemImage: String, role: ButtonRole? = nil, action: @escaping () async -> Void) {
        self.init(role: role, action: action) { Label(title, systemImage: systemImage) }
    }
}

/// A button label with a small spinner beside it while its action runs, or in its place where
/// the button can't grow (`progressReplacesLabel`, a round control).
struct ProgressLabel<Content: View>: View {
    let isRunning: Bool
    @ViewBuilder let content: () -> Content
    @Environment(\.progressReplacesLabel) private var replacesLabel

    var body: some View {
        if replacesLabel {
            content()
                .opacity(isRunning ? 0 : 1)
                .overlay {
                    if isRunning { spinner }
                }
        } else {
            HStack(spacing: 8) {
                content()
                if isRunning { spinner }
            }
        }
    }

    private var spinner: some View {
        ProgressView()
            .controlSize(.small)
            .accessibilityLabel(Text("In Progress"))
    }
}

extension EnvironmentValues {
    @Entry var progressReplacesLabel = false
}

/// The actions on one screen that must not run at the same time.
@Observable
final class BusyScope {
    private var running = 0

    var isBusy: Bool { running > 0 }

    func begin() { running += 1 }
    func end() { running -= 1 }
}

extension View {
    /// Makes the actions inside one busy scope: while one runs, the others wait.
    func busyScope() -> some View {
        modifier(BusyScopeOwner())
    }

    /// Disables a control that isn't an `AsyncButton` (a Cancel button, a text field the action
    /// reads) while an action in its busy scope runs.
    func disabledWhileBusy() -> some View {
        modifier(DisabledWhileBusy())
    }
}

private struct BusyScopeOwner: ViewModifier {
    @State private var scope = BusyScope()

    func body(content: Content) -> some View {
        content.environment(scope)
    }
}

private struct DisabledWhileBusy: ViewModifier {
    @Environment(BusyScope.self) private var scope: BusyScope?

    func body(content: Content) -> some View {
        content.disabled(scope?.isBusy ?? false)
    }
}
