import PotooInterface

@MainActor package protocol EndableGame {
    var canEnd: Bool { get }
    func stop()
    func end(_ done: @escaping @MainActor () -> Void)
}

@MainActor package protocol InProcessGame: EndableGame, Sendable {
    func focus(_ event: GameFocus.Event)
    func holdInput(_ hold: Bool)
}

@MainActor package protocol GameScreen {
    func leave()
    func close()
}

/// A start waits until the image of the game before it is dormant, since that image puts its
/// environment back as it goes. One that never gets there refuses the start instead of hanging it.
@MainActor package final class FrameworkImages {
    private let screen: any GameScreen
    private var ending = false
    package private(set) var hasEnded = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    package init(screen: any GameScreen) {
        self.screen = screen
    }

    package func end(_ game: some EndableGame) {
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
            resumeWaiting()
        }
    }

    package func idle(atMost cap: Duration = .seconds(20)) async throws(Reason) {
        guard ending else { return }
        let limit = Task {
            try await Task.sleep(for: cap)
            resumeWaiting()
        }
        await withCheckedContinuation { waiting.append($0) }
        limit.cancel()
        if ending { throw .previousGameEnding }
    }

    private func resumeWaiting() {
        let resumed = waiting
        waiting = []
        resumed.forEach { $0.resume() }
    }
}
