import Foundation
import PotooInterface
import PotooKeeping
import PotooNxnative
import PotooTestSupport
import Synchronization
import Testing
@testable import PotooPPSSPP

@MainActor @Suite(.timeLimit(.minutes(1))) struct InAppGameTests {
    private final class Stage: PSPStage {
        var starts = true
        var isPaused: Bool?
        var soundRestarts = 0
        var canShare = true
        var told: (@Sendable (PSPEvent, Int64, String) -> Void)?

        func start(_ config: String, paused: Bool, menu: @escaping @Sendable () -> Void, told: @escaping @Sendable (PSPEvent, Int64, String) -> Void) -> Bool {
            isPaused = paused
            self.told = told
            return starts
        }

        func pause(_ paused: Bool) { isPaused = paused }
        func restartSound() { soundRestarts += 1 }
        func holdInput(_ hold: Bool) {}
        func guest(_ number: Int, holds pad: PadState?) {}
        func share(with tap: (any GameTap)?, at size: GamePictureSize) -> Bool { canShare }
        func end() async {}
    }

    /// Holds its game as the app's does.
    private struct Front: PSPFront {
        let game: InAppGame
        var isActive = true
        var hasWindow = true

        func show(leaving: @escaping @Sendable () async -> Void) -> Bool { hasWindow }
        func overlay(_ state: OverlayState) {}
        func bringForward() -> Bool { true }
        func end() { game.end {} }
    }

    private final class Exits: Sendable {
        let last = Mutex<Int32?>(nil)
        var status: Int32? { last.withLock { $0 } }
    }

    private let exits = Exits()

    private func game(on stage: Stage) -> InAppGame {
        InAppGame(stage, log: nil) { [exits] exit in exits.last.withLock { $0 = exit.status } }
    }

    private func plays(_ front: Front) -> Bool { front.game.start("{}", on: front) {} }

    @Test(arguments: [true, false]) func nothingOfAGameIsLeftWhenItIsOver(starts: Bool) async throws {
        let stage = Stage()
        stage.starts = starts
        weak var left: InAppGame?
        do {
            let game = game(on: stage)
            left = game
            #expect(plays(Front(game: game)) == starts)
        }
        if starts { stage.told?(.quit, 0, "") }
        try await eventually { left == nil && exits.status == (starts ? 0 : 1) }
    }

    @Test func aGameThatStartsAfterThePlayerLeftWaitsForThem() {
        let stage = Stage(), game = game(on: stage)
        #expect(plays(Front(game: game, isActive: false)))
        #expect(stage.isPaused == true)
        game.focus(3)
        #expect(stage.isPaused == false)
    }

    @Test func aGamesSoundComesBackWhenACallIsOver() async {
        let stage = Stage(), game = game(on: stage)
        #expect(plays(Front(game: game)))
        await game.leaveSound(true)
        #expect(stage.soundRestarts == 0)
        await game.leaveSound(false)
        #expect(stage.soundRestarts == 1)
    }

    @Test func anEngineFromBeforeSharingSaysTheGameNeedsAnUpdate() async throws {
        let stage = Stage(), game = game(on: stage)
        #expect(plays(Front(game: game)))
        try await game.checkSharing()
        stage.canShare = false
        await #expect(throws: Reason.engineTooOldToShare) { try await game.checkSharing() }
        await #expect(throws: Reason.engineTooOldToShare) { try await game.share(with: nil, at: GamePictureSize(side: 720, framesPerSecond: 30)) }
    }

    @Test func aGameWithoutAWindowDoesNotStart() {
        let stage = Stage(), game = game(on: stage)
        #expect(!plays(Front(game: game, hasWindow: false)))
        #expect(stage.told == nil)
    }

    @Test func anEngineThatFailsWhileItPlaysIsNoQuit() async throws {
        let stage = Stage(), game = game(on: stage)
        #expect(plays(Front(game: game)))
        stage.told?(.frame, 1, "")
        stage.told?(.failed, 0, "The game crashed.")
        try await eventually { exits.status == 1 }
    }
}
