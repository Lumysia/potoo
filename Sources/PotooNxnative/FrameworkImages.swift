@MainActor protocol EndableGame {
    var canEnd: Bool { get }
    func stop()
    func end(_ done: @escaping @MainActor () -> Void)
}

@MainActor protocol GameScreen {
    func leave()
    func close()
}

/// A start waits until the image of the game before it is dormant, since that image puts its
/// environment back as it goes.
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
