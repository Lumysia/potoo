import BurrowCore
import PotooAppModel
import PotooInterface
import SwiftUI

/// The actions of a chat as menu buttons, those that end something set apart at the bottom, as
/// Messages lists them. The same list fills a row's context menu and a chat's own menu.
struct ChatActionButtons: View {
    let scope: Scope
    let actions: [ChatAction]
    let run: (ChatAction) -> Void

    var body: some View {
        Section {
            ForEach(actions.filter { !$0.isDestructive }, id: \.self, content: button)
        }
        Section {
            ForEach(actions.filter(\.isDestructive), id: \.self, content: button)
        }
    }

    private func button(_ action: ChatAction) -> some View {
        Button(role: action.isDestructive ? .destructive : nil) {
            run(action)
        } label: {
            ChatActionLabel(action: action, scope: scope)
        }
    }
}

struct ChatActionLabel: View {
    let action: ChatAction
    let scope: Scope

    var body: some View {
        Label { action.title(in: scope) } icon: { Image(systemName: action.systemImage(in: scope)) }
    }
}

extension ChatAction {
    func title(in scope: Scope) -> Text {
        switch self {
        case .markRead: Text("Mark as Read")
        case .mute: Text("Mute")
        case .unmute: Text("Unmute")
        case .favorite: Text("Add to Favorites")
        case .unfavorite: Text("Remove from Favorites")
        case .showInfo:
            if case .group = scope { Text("Group Info") } else { Text("Profile") }
        case .delete: Text("Delete Chat")
        case .removeFriend: Text("Remove Friend")
        case .leaveGroup: Text("Leave Group")
        }
    }

    func systemImage(in scope: Scope) -> String {
        switch self {
        case .markRead: "envelope.open"
        case .mute: "bell.slash"
        case .unmute: "bell"
        case .favorite: "star"
        case .unfavorite: "star.slash"
        case .showInfo: if case .group = scope { "info.circle" } else { "person.crop.circle" }
        case .delete: "trash"
        case .removeFriend: "person.badge.minus"
        case .leaveGroup: "rectangle.portrait.and.arrow.right"
        }
    }

    /// What asking before this action says under its question, when it says anything.
    var consequence: Text? {
        switch self {
        case .delete: Text("Its messages are deleted from all your devices.")
        case .removeFriend: Text("You stop seeing each other’s status and rooms. You can add them again later.")
        case .leaveGroup: Text("You stop getting its messages. An admin can add you again.")
        case .markRead, .mute, .unmute, .favorite, .unfavorite, .showInfo: nil
        }
    }

    /// The question asked before this action ends something in the chat titled `title`.
    func question(in scope: Scope, title: String) -> Text {
        switch self {
        case .removeFriend: Text("Remove \(title)?")
        case .leaveGroup: Text("Leave \(title)?")
        default: scope == .own ? Text("Delete Everything in Saved Messages?") : Text("Delete Your Chat with \(title)?")
        }
    }
}

/// Runs a chat's actions wherever they are offered: the quick ones at once, Profile and Group
/// Info through the caller, and those that end something after asking.
@MainActor
@Observable
final class ChatActionRunner {
    let model: FriendsModel
    var asking: ChatAction?
    let scope: Scope
    private let showInfo: () -> Void
    private let ended: (ChatAction) -> Void

    init(scope: Scope, model: FriendsModel, showInfo: @escaping () -> Void, ended: @escaping (ChatAction) -> Void) {
        self.scope = scope
        self.model = model
        self.showInfo = showInfo
        self.ended = ended
    }

    func run(_ action: ChatAction) {
        switch action {
        case .markRead: Task { await model.markRead(in: scope) }
        case .mute: Task { await model.setMuted(true, in: scope) }
        case .unmute: Task { await model.setMuted(false, in: scope) }
        case .favorite, .unfavorite:
            guard case .pair(let person) = scope else { return }
            Task { await model.setFavorite(action == .favorite, person) }
        case .showInfo: showInfo()
        case .delete, .removeFriend, .leaveGroup: asking = action
        }
    }

    func confirm(_ action: ChatAction) async {
        let done: Bool
        switch (action, scope) {
        case (.delete, _): done = await model.delete(scope)
        case (.removeFriend, .pair(let person)): done = await model.removeFriend(person)
        case (.leaveGroup, .group(let group)): done = await model.leave(group)
        default: done = false
        }
        if done { ended(action) }
    }
}

extension View {
    /// Asks before the action the runner holds ends a chat, a friendship or a membership.
    func chatActionConfirmation(_ runner: ChatActionRunner, title: String) -> some View {
        confirmationDialog(
            (runner.asking ?? .delete).question(in: runner.scope, title: title),
            isPresented: Binding(get: { runner.asking != nil }, set: { if !$0 { runner.asking = nil } }),
            titleVisibility: .visible,
            presenting: runner.asking
        ) { action in
            AsyncButton(role: .destructive) {
                await runner.confirm(action)
            } label: {
                ChatActionLabel(action: action, scope: .own).labelStyle(.titleOnly)
            }
        } message: { action in
            if let consequence = action.consequence { consequence }
        }
    }
}

extension ChatActionRunner {
    /// The chat's actions as a controller's menu panel, those that end something last. Those ask
    /// first in a panel of their own that starts on Cancel, since a controller can't answer the
    /// system's dialog.
    func panel(title: String, show: @escaping (ChoiceList) -> Void) -> ChoiceList {
        let actions = model.actions(for: scope)
        let ordered = actions.filter { !$0.isDestructive } + actions.filter(\.isDestructive)
        let choices = ordered.map { action in
            Choice(id: "\(action)", title: action.title(in: scope), systemImage: action.systemImage(in: scope), role: action.isDestructive ? .destructive : nil) {
                if action.isDestructive {
                    show(self.confirmation(action, title: title))
                } else {
                    self.run(action)
                }
            }
        }
        return ChoiceList(id: "chat-\(scope)", title: Text(verbatim: title), choices: choices)
    }

    private func confirmation(_ action: ChatAction, title: String) -> ChoiceList {
        ChoiceList(id: "confirm-\(action)-\(scope)", title: action.question(in: scope, title: title), message: action.consequence, choices: [
            Choice(id: "confirm", title: action.title(in: .own), role: .destructive) { Task { await self.confirm(action) } },
        ], startsOnCancel: true)
    }
}

/// A row of the chat list with its actions: the whole set in its context menu, and as swipes the
/// ones Messages puts there, Mark as Read and Favorite from the leading edge, Delete and Mute from
/// the trailing.
private struct ChatRowActions: ViewModifier {
    let scope: Scope
    let title: String
    @State private var runner: ChatActionRunner

    init(scope: Scope, title: String, model: FriendsModel, showInfo: @escaping () -> Void, ended: @escaping (ChatAction) -> Void) {
        self.scope = scope
        self.title = title
        _runner = State(initialValue: ChatActionRunner(scope: scope, model: model, showInfo: showInfo, ended: ended))
    }

    func body(content: Content) -> some View {
        let actions = runner.model.actions(for: scope)
        content
            .contextMenu {
                ChatActionButtons(scope: scope, actions: actions, run: runner.run)
            }
            .swipeActions(edge: .leading) {
                if actions.contains(.markRead) { swipe(.markRead).tint(Theme.unread) }
                if let favorite = actions.first(where: { $0 == .favorite || $0 == .unfavorite }) { swipe(favorite).tint(Theme.favorite) }
            }
            .swipeActions(edge: .trailing) {
                if actions.contains(.delete) { swipe(.delete).tint(Theme.destructive) }
                if let mute = actions.first(where: { $0 == .mute || $0 == .unmute }) { swipe(mute).tint(Theme.mute) }
            }
            .chatActionConfirmation(runner, title: title)
    }

    private func swipe(_ action: ChatAction) -> some View {
        Button { runner.run(action) } label: { ChatActionLabel(action: action, scope: scope) }
    }
}

extension View {
    func chatRowActions(_ scope: Scope, title: String, model: FriendsModel, showInfo: @escaping () -> Void, ended: @escaping (ChatAction) -> Void) -> some View {
        modifier(ChatRowActions(scope: scope, title: title, model: model, showInfo: showInfo, ended: ended))
    }
}

/// A chat's own menu behind "⋯" in its bar, with the same actions as its row in the list. In the
/// Mac's bar, which is the page's own and no toolbar, it is a round glass button of its own.
struct ChatMenu: View {
    #if os(macOS)
    private static let side: CGFloat = 32
    #endif
    let scope: Scope
    let title: String
    @State private var runner: ChatActionRunner
    @Environment(\.showChoices) private var showChoices

    init(scope: Scope, title: String, model: FriendsModel, showInfo: @escaping () -> Void, ended: @escaping (ChatAction) -> Void) {
        self.scope = scope
        self.title = title
        _runner = State(initialValue: ChatActionRunner(scope: scope, model: model, showInfo: showInfo, ended: ended))
    }

    var body: some View {
        let actions = runner.model.actions(for: scope)
        if !actions.isEmpty {
            Menu {
                ChatActionButtons(scope: scope, actions: actions, run: runner.run)
            } label: {
                Label("More", systemImage: "ellipsis")
            }
            #if os(macOS)
            .glassCircle(side: Self.side)
            #else
            .menuIndicator(.hidden)
            #endif
            .controllerOpens(runner.panel(title: title, show: showChoices), shape: .circle)
            .chatActionConfirmation(runner, title: title)
        }
    }
}

extension AppModel {
    /// Leaves the chat on screen once it is gone from the list: a group left, or a chat deleted
    /// with someone who isn't a friend.
    func chatEnded(_ scope: Scope, by action: ChatAction, in model: FriendsModel) {
        guard friendsDestination == .chat(scope), action != .removeFriend else { return }
        if action == .leaveGroup || model.person(in: scope)?.relation != .friend { friendsDestination = nil }
    }
}
