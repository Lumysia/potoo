#if os(macOS) || os(Linux)
import Foundation
import PotooInterface
import Synchronization

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Games that are programs of their own.
package struct ChildGames: GameLauncher {
    package init() {}

    package func start(_ launch: GameLaunch, alive: AliveLock, leaving: @escaping @Sendable () async -> Void, exited: @escaping @Sendable (ExitRecord) -> Void) async throws(Reason) -> any RunningGame {
        try PlayedGame.start(launch, alive: alive, exited: exited)
    }

    package func running(_ pid: Int32, alive: AliveLock) -> (any RunningGame)? {
        PlayedGame(pid: pid) { alive.isHeld }
    }
}

package struct PlayedGame: RunningGame {
    static let patience: Duration = .seconds(30)

    package let pid: Int32
    private let runs: @Sendable () -> Bool
    private let capture = GameCapture()

    package init(pid: Int32, isRunning: @escaping @Sendable () -> Bool) {
        self.pid = pid
        runs = isRunning
    }

    package func isRunning() -> Bool { runs() }

    package func overlay(_ state: OverlayState) async {}

    package func bringForward() async -> Bool { await GameProcess.bringForward(pid) }

    package func checkSharing() async throws(Reason) { try await capture.check(pid) }

    package func share(with tap: (any GameTap)?, at size: GamePictureSize) async throws(Reason) { try await capture.share(pid, with: tap, at: size) }

    package func overlayRequests() -> AsyncStream<Void> { AsyncStream { $0.finish() } }

    package func stop(asking: Bool) async {
        if asking, await GameProcess.quit(pid) {
            let end = ContinuousClock.now + Self.patience
            while isRunning(), ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(200)) }
        }
        if isRunning() { kill(pid, SIGTERM) }
    }

    static func start(_ launch: GameLaunch, alive: AliveLock, exited: @escaping @Sendable (ExitRecord) -> Void) throws(Reason) -> PlayedGame {
        guard FileManager.default.isExecutableFile(atPath: launch.program.path) else { throw Reason.notInstalled.with(["missing": "launcher"]) }
        let held = try alive.hold()
        defer { try? held.close() }
        let output = launch.output.flatMap { log in
            FileManager.default.createFile(atPath: log.path, contents: nil) ? try? FileHandle(forWritingTo: log) : nil
        }
        defer { try? output?.close() }
        let process = Process()
        process.executableURL = launch.program
        process.arguments = launch.arguments
        process.environment = launch.environment
        process.standardInput = held
        process.standardOutput = output ?? FileHandle.nullDevice
        process.standardError = output ?? FileHandle.nullDevice
        process.terminationHandler = { process in
            let record = ExitRecord(kind: process.terminationReason == .uncaughtSignal ? .signalled : .exited, status: process.terminationStatus, at: Date())
            alive.released { exited(record) }
        }
        do {
            try process.run()
        } catch {
            throw Reason.launchFailed.with(["phase": "spawn", "error": GameProcess.cause(of: error)])
        }
        return PlayedGame(pid: process.processIdentifier) { alive.isHeld }
    }
}
#endif
