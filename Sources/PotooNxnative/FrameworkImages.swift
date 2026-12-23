@MainActor protocol EndableGame {
    /// Whether the game can end and leave the process running; an older framework can't.
    var canEnd: Bool { get }
    /// Ends the game and the process with it.
    func stop()
    func end(_ done: @escaping @MainActor () -> Void)
}

@MainActor protocol GameScreen {
    /// Puts the app back in front of a game that is ending.
    func leave()
    /// Lets go of the view of a game that has ended.
    func close()
}

/// Ends games on the main thread, one at a time: a start waits until the image of the game
/// before it is dormant, since that image puts its environment back as it goes. The screen
/// is the app's again from the moment the end is asked for, however long the engine takes.
@MainActor final class FrameworkImages {
    private let screen: any GameScreen
    private var ending = false
    private(set) var hasEnded = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(screen: any GameScreen) {
        self.screen = screen
    }

    func end(_ game: some EndableGame) {
        guard game.canEnd else {
            game.stop()
            return
        }
        ending = true
        screen.leave()
        game.end { [self] in
            screen.close()
            ending = false
            hasEnded = true
            let resumed = waiting
            waiting = []
            resumed.forEach { $0.resume() }
        }
    }

    func idle() async {
        guard ending else { return }
        await withCheckedContinuation { waiting.append($0) }
    }
}
