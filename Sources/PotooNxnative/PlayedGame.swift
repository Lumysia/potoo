#if os(macOS) || os(Linux)
import Foundation
import PotooInterface
import Synchronization

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

package struct PlayedGame: Sendable {
    static let patience: Duration = .seconds(30)

    package let pid: Int32
    package let isRunning: @Sendable () -> Bool

    package init(pid: Int32, isRunning: @escaping @Sendable () -> Bool) {
        self.pid = pid
        self.isRunning = isRunning
    }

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
