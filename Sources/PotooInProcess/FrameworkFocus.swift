#if os(iOS)
import Darwin
import PotooInterface
import UIKit

@MainActor package protocol InProcessGame: EndableGame, Sendable {
    func focus(_ event: GameFocus.Event)
    func holdInput(_ hold: Bool)
}

/// A game running in this process, in front of the app or behind it.
@MainActor package final class FrameworkFocus: Sendable {
    private let game: any InProcessGame
    private var state = GameFocus()

    package init(game: any InProcessGame) {
        self.game = game
    }

    /// Waits until the game before has gone, whichever engine ran it.
    package static func ready() async throws(Reason) {
        try await FrameworkImages.shared.idle()
        if FrameworkImages.shared.hasEnded {
            await MemorySettle().wait(reading: { os_proc_available_memory() })
        }
    }

    package func show(_ controller: UIViewController, leaving: @escaping @Sendable () async -> Void) {
        GameWindow.shared.show(controller) { [self] event in
            if event == GameFocus.leftTheApp {
                let time = BackgroundTime("cloud save")
                Task {
                    await leaving()
                    time.end()
                }
            }
            tell(state.scene(event))
        }
    }

    package func end() {
        guard !state.ended else { return }
        state.end()
        FrameworkImages.shared.end(game)
    }

    package func overlay(_ overlay: OverlayState) {
        switch overlay {
        case .shown(let suspendsGame):
            game.holdInput(true)
            tell(state.suspend(suspendsGame))
        case .hidden:
            tell(state.suspend(false))
            game.holdInput(false)
        }
    }

    private func tell(_ events: [GameFocus.Event]) {
        for event in events { game.focus(event) }
    }
}
#endif
