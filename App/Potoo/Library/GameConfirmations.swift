import PotooAppModel
import PotooInterface
import SwiftUI

extension View {
    /// Asks before installing a game, which can take a while and much space, before stopping
    /// its preparation, before quitting it while it runs, before removing it from this device, and
    /// before a link from outside the app starts it or takes the player into a room.
    /// While a controller is in use it asks in a menu panel, since a controller can't answer the
    /// system's dialog.
    func gameConfirmations(_ confirming: Binding<GameConfirmation?>) -> some View {
        modifier(GameConfirmations(confirming: confirming))
    }
}

private struct GameConfirmations: ViewModifier {
    @Binding var confirming: GameConfirmation?
    @Environment(AppModel.self) private var app
    @State private var failure: Reason?
    @State private var presentation = QuestionPresentation<GameConfirmation>()

    private var installing: Game? {
        if case .install(let game) = confirming { game } else { nil }
    }

    private var stopping: Game? {
        if case .stop(let game) = confirming { game } else { nil }
    }

    private var quitting: Game? {
        if case .quit(let game) = confirming { game } else { nil }
    }

    private var removing: Game? {
        if case .remove(let game) = confirming { game } else { nil }
    }

    private var linked: AppRoute? {
        if case .linked(let route) = confirming { route } else { nil }
    }

    /// The game's name here. The link's own name for it is whatever its author wrote.
    private func name(_ title: TitleID) -> String? {
        app.library.games.first { $0.id == title }?.name
    }

    private func linkedTitle(_ route: AppRoute) -> Text {
        switch route {
        case .join(let pass): name(pass.title).map { Text("Join a Room in \($0)?") } ?? Text("Join a Room?")
        case .play(let title): name(title).map { Text("Play \($0)?") } ?? Text("Play a Game?")
        default: Text(verbatim: "")
        }
    }

    private func linkedMessage(_ route: AppRoute) -> Text {
        if case .join = route {
            Text("This came from a link. The people in the room will see your name and play with your device over the network, so join only if you know who sent it.")
        } else {
            Text("A link asks to start this game.")
        }
    }

    private func linkedAction(_ route: AppRoute) -> Text {
        if case .join = route { Text("Join Room") } else { Text("Play") }
    }

    private var usesPanel: Bool { presentation.usesPanel(for: confirming) }

    private var panel: Binding<ChoiceList?> {
        Binding(get: { usesPanel ? confirming.map(question) : nil }, set: { if $0 == nil { confirming = nil } })
    }

    private func question(_ confirmation: GameConfirmation) -> ChoiceList {
        switch confirmation {
        case .install(let game):
            ChoiceList(id: "install-\(game.id)", title: Text("Install \(game.name) on This Device?"), choices: [
                Choice(id: "install", title: Text("Install")) { Task { failure = await app.library.install(game.id) } },
            ])
        case .stop(let game):
            ChoiceList(id: "stop-\(game.id)", title: Text("Stop Preparing This Game?"), message: Text("Only this device stops. What’s already installed stays as it is."), choices: [
                Choice(id: "stop", title: Text("Stop Preparing"), role: .destructive) { Task { await app.library.stopPreparing(game.id) } },
            ], startsOnCancel: true)
        case .quit(let game):
            ChoiceList(id: "quit-\(game.id)", title: Text("Quit \(game.name)?"), choices: [
                Choice(id: "quit", title: Text("Quit Game"), role: .destructive) { Task { await app.play.quit() } },
            ], startsOnCancel: true)
        case .remove(let game):
            ChoiceList(id: "remove-\(game.id)", title: Text("Remove \(game.name) from This Device?"), message: Text("Your saves are kept. If a build host still has the game, you can add it again from the Library."), choices: [
                Choice(id: "remove", title: Text("Remove"), role: .destructive) { Task { failure = await app.remove(game.id) } },
            ], startsOnCancel: true)
        case .linked(let route):
            ChoiceList(id: "linked", title: linkedTitle(route), message: linkedMessage(route), choices: [
                Choice(id: "open", title: linkedAction(route)) { app.open(route) },
            ], startsOnCancel: true)
        }
    }

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                installing.map { Text("Install \($0.name) on This Device?") } ?? Text(verbatim: ""),
                isPresented: Binding(get: { installing != nil && !usesPanel }, set: { if !$0 { confirming = nil } }),
                titleVisibility: .visible,
                presenting: installing
            ) { game in
                AsyncButton("Install") { failure = await app.library.install(game.id) }
            }
            .confirmationDialog(
                Text("Stop Preparing This Game?"),
                isPresented: Binding(get: { stopping != nil && !usesPanel }, set: { if !$0 { confirming = nil } }),
                titleVisibility: .visible,
                presenting: stopping
            ) { game in
                AsyncButton("Stop Preparing", role: .destructive) { await app.library.stopPreparing(game.id) }
            } message: { _ in
                Text("Only this device stops. What’s already installed stays as it is.")
            }
            .confirmationDialog(
                quitting.map { Text("Quit \($0.name)?") } ?? Text(verbatim: ""),
                isPresented: Binding(get: { quitting != nil && !usesPanel }, set: { if !$0 { confirming = nil } }),
                titleVisibility: .visible,
                presenting: quitting
            ) { _ in
                AsyncButton("Quit Game", role: .destructive) { await app.play.quit() }
            }
            .confirmationDialog(
                removing.map { Text("Remove \($0.name) from This Device?") } ?? Text(verbatim: ""),
                isPresented: Binding(get: { removing != nil && !usesPanel }, set: { if !$0 { confirming = nil } }),
                titleVisibility: .visible,
                presenting: removing
            ) { game in
                AsyncButton("Remove", role: .destructive) { failure = await app.remove(game.id) }
            } message: { _ in
                Text("Your saves are kept. If a build host still has the game, you can add it again from the Library.")
            }
            .confirmationDialog(
                linked.map(linkedTitle) ?? Text(verbatim: ""),
                isPresented: Binding(get: { linked != nil && !usesPanel }, set: { if !$0 { confirming = nil } }),
                titleVisibility: .visible,
                presenting: linked
            ) { route in
                Button { app.open(route) } label: { linkedAction(route) }
            } message: { linkedMessage($0) }
            .choicePanel(panel)
            .controllerCommands(layer: InputLayer.alert, isEnabled: confirming != nil && !usesPanel) { command in
                if command == .back { confirming = nil }
                return true
            }
            .asking(confirming, in: $presentation)
            .failureAlert($failure)
    }
}
