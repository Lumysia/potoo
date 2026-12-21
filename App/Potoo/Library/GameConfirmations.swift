import PotooAppModel
import PotooInterface
import SwiftUI

extension View {
    /// Asks before installing a game, which can take a while and much space, before stopping
    /// its preparation, before quitting it while it runs, and before removing it from this device.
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

    private var stopping: Game? {
        if case .stop(let game) = confirming { game } else { nil }
    }

    private var quitting: Game? {
        if case .quit(let game) = confirming { game } else { nil }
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
                Text("Stop Preparing This Game?"),
                isPresented: Binding(get: { stopping != nil }, set: { if !$0 { confirming = nil } }),
                titleVisibility: .visible,
                presenting: stopping
            ) { game in
                AsyncButton("Stop Preparing", role: .destructive) { await app.library.stopPreparing(game.id) }
            } message: { _ in
                Text("Only this device stops. What’s already installed stays as it is.")
            }
            .confirmationDialog(
                quitting.map { Text("Quit \($0.name)?") } ?? Text(verbatim: ""),
                isPresented: Binding(get: { quitting != nil }, set: { if !$0 { confirming = nil } }),
                titleVisibility: .visible,
                presenting: quitting
            ) { _ in
                AsyncButton("Quit Game", role: .destructive) { await app.play.quit() }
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
