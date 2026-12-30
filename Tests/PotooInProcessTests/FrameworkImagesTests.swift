import PotooInterface
import Testing
@testable import PotooInProcess

@MainActor private final class Screen: GameScreen {
    var events: [String] = []
    func leave() { events.append("leave") }
    func close() { events.append("close") }
}

@MainActor private final class Game: EndableGame {
    let canEnd: Bool
    var stopped = false
    var done: (@MainActor () -> Void)?
    init(canEnd: Bool = true) { self.canEnd = canEnd }
    func stop() { stopped = true }
    func end(_ done: @escaping @MainActor () -> Void) { self.done = done }
}

@MainActor @Suite struct FrameworkImagesTests {
    @Test func theAppIsBackBeforeTheEngineHasFinishedEnding() {
        let screen = Screen()
        let game = Game()
        let images = FrameworkImages(screen: screen)
        images.end(game)
        #expect(screen.events == ["leave"])
        #expect(!images.hasEnded)
        game.done?()
        #expect(screen.events == ["leave", "close"])
        #expect(images.hasEnded)
    }

    @Test func theNextGameWaitsForTheEndingOne() async throws {
        let game = Game()
        let images = FrameworkImages(screen: Screen())
        images.end(game)
        var idle = false
        let waiter = Task {
            try await images.idle()
            idle = true
        }
        await Task.yield()
        #expect(!idle)
        game.done?()
        try await waiter.value
        #expect(idle)
    }

    @Test func aGameThatNeverFinishesEndingRefusesTheNextOne() async throws {
        let game = Game()
        let images = FrameworkImages(screen: Screen())
        images.end(game)
        await #expect(throws: Reason.previousGameEnding) { try await images.idle(atMost: .milliseconds(10)) }
        game.done?()
        try await images.idle(atMost: .milliseconds(10))
        #expect(images.hasEnded)
    }

    @Test func aGameThatCannotEndStopsWithTheProcess() {
        let screen = Screen()
        let game = Game(canEnd: false)
        FrameworkImages(screen: screen).end(game)
        #expect(game.stopped)
        #expect(screen.events.isEmpty)
    }
}
