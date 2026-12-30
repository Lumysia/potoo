import Foundation
import PotooInProcess
import PotooInterface
import PotooKeeping
import Synchronization

enum PSPEvent: Int32 {
    case started = 1
    case frame
    case output
    case failed
    case ended
    case quit
}

/// The engine with its picture, its sound and what the player presses.
@MainActor protocol PSPStage: Sendable {
    /// `told` is called on the engine's own thread until `end` returns.
    func start(_ config: String, paused: Bool, menu: @escaping @Sendable () -> Void, told: @escaping @Sendable (PSPEvent, Int64, String) -> Void) -> Bool
    func pause(_ paused: Bool)
    /// After a call, which ends the app's audio session and the game's sound with it.
    func restartSound()
    func holdInput(_ hold: Bool)
    /// The console has one player, so everybody presses its buttons. `pad` is nil once the guest left.
    func guest(_ number: Int, holds pad: PadState?)
    /// False for a build of the engine from before it could.
    var canShare: Bool { get }
    func share(with tap: (any GameTap)?, at size: GamePictureSize) -> Bool
    /// Returns once everything is saved, stopped and freed.
    func end() async
}

/// Where the game is on the device's screen.
@MainActor protocol PSPFront: Sendable {
    /// False when the app has no window to show it in.
    func show(leaving: @escaping @Sendable () async -> Void) -> Bool
    /// The player sees it now. A game may be ready only after its player has left the app.
    var isActive: Bool { get }
    func overlay(_ state: OverlayState)
    func bringForward() -> Bool
    func end()
}

/// One start of a PSP game inside the app.
@MainActor final class InAppGame: InProcessGame, RunningGame {
    nonisolated let pid = ProcessInfo.processInfo.processIdentifier
    let canEnd = true

    private nonisolated let runs = Mutex(true)
    private nonisolated let menu = EventHub<Void>()
    private let stage: any PSPStage
    private let log: FileHandle?
    private let exited: @Sendable (ExitRecord) -> Void
    /// It holds the game too, so it goes when the game has ended.
    private var front: (any PSPFront)?
    private var status: Int32 = 0

    init(_ stage: any PSPStage, log: URL?, exited: @escaping @Sendable (ExitRecord) -> Void) {
        self.stage = stage
        self.log = log.flatMap { FileManager.default.createFile(atPath: $0.path, contents: nil) ? try? FileHandle(forWritingTo: $0) : nil }
        self.exited = exited
    }

    func start(_ config: String, on front: any PSPFront, leaving: @escaping @Sendable () async -> Void) -> Bool {
        self.front = front
        let started = front.show(leaving: leaving) && stage.start(config, paused: !front.isActive, menu: { [menu] in menu.send(()) }) { [weak self] event, value, text in
            guard event == .failed || event == .quit || (event == .frame && value == 1) else { return }
            Task { @MainActor in self?.take(event, text) }
        }
        if !started {
            status = 1
            front.end()
        }
        return started
    }

    private func take(_ event: PSPEvent, _ text: String) {
        switch event {
        case .frame:
            say(PSPHome.shown)
        case .failed:
            status = 1
            say(PSPHome.failed + text)
            front?.end()
        case .quit:
            front?.end()
        case .started, .output, .ended:
            break
        }
    }

    private func say(_ line: String) {
        try? log?.write(contentsOf: Data((line + "\n").utf8))
    }

    func stop() {}

    func end(_ done: @escaping @MainActor () -> Void) {
        Task {
            await stage.end()
            done()
            say(PSPHome.ended)
            try? log?.close()
            runs.withLock { $0 = false }
            menu.finish()
            front = nil
            exited(ExitRecord(kind: .exited, status: status, at: Date()))
        }
    }

    func focus(_ event: GameFocus.Event) { stage.pause(event != GameFocus.isActive) }

    func holdInput(_ hold: Bool) { stage.holdInput(hold) }

    nonisolated func isRunning() -> Bool { runs.withLock { $0 } }

    nonisolated func stop(asking: Bool) async { await front?.end() }

    nonisolated func overlay(_ state: OverlayState) async { await front?.overlay(state) }

    nonisolated func leaveSound(_ isLeft: Bool) async {
        if !isLeft { await MainActor.run { stage.restartSound() } }
    }

    nonisolated func guest(_ number: Int, holds pad: PadState?) async throws(Reason) { await stage.guest(number, holds: pad) }

    nonisolated func checkSharing() async throws(Reason) {
        guard await stage.canShare else { throw Reason.engineTooOldToShare }
    }

    nonisolated func share(with tap: (any GameTap)?, at size: GamePictureSize) async throws(Reason) {
        guard await stage.share(with: tap, at: size) else { throw Reason.engineTooOldToShare }
    }

    nonisolated func bringForward() async -> Bool { await front?.bringForward() ?? false }

    nonisolated func overlayRequests() -> AsyncStream<Void> { menu.subscribe() }
}
