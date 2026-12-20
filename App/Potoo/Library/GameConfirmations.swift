import PotooAppModel
import PotooInterface
import SwiftUI

/// What a game's menu asks the player to confirm before it happens.
enum GameConfirmation: Hashable {
    case install(Game)
    case remove(Game)
}

extension View {
    /// Asks before installing a game, which can take a while and much space, and before
    /// removing one from this device.
    func gameConfirmations(_ confirming: Binding<GameConfirmation?>) -> some View {
        modifier(GameConfirmations(confirming: confirming))
    }
}

private struct GameConfirmations: ViewModifier {
    @Binding var confirming: GameConfirmation?
    @Environment(AppModel.self) private var app
    @State private var failure: Reason?

    private var installing: Game? {
        if case .install(let game) = confirming { game } else { nil }
    }

    private var removing: Game? {
        if case .remove(let game) = confirming { game } else { nil }
    }

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                installing.map { Text("Install \($0.name) on This Device?") } ?? Text(verbatim: ""),
                isPresented: Binding(get: { installing != nil }, set: { if !$0 { confirming = nil } }),
                titleVisibility: .visible,
                presenting: installing
            ) { game in
                AsyncButton("Install") { failure = await app.library.install(game.id) }
            }
            .confirmationDialog(
                removing.map { Text("Remove \($0.name) from This Device?") } ?? Text(verbatim: ""),
                isPresented: Binding(get: { removing != nil }, set: { if !$0 { confirming = nil } }),
                titleVisibility: .visible,
                presenting: removing
            ) { game in
                AsyncButton("Remove", role: .destructive) { failure = await app.remove(game.id) }
            } message: { _ in
                Text("Your saves stay in iCloud. If a build host still has the game, you can add it again from the Library.")
            }
            .failureAlert($failure)
    }
}
