import Foundation
import PotooInterface
import Synchronization

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

protocol GameStarter: Sendable {
    func start(_ layout: GameLayout, environment: [String: String], alive: FileHandle, exited: @escaping @Sendable (ExitRecord) -> Void) throws(Reason) -> any GameControl
}

struct ChildProcessStarter: GameStarter {
    func start(_ layout: GameLayout, environment: [String: String], alive: FileHandle, exited: @escaping @Sendable (ExitRecord) -> Void) throws(Reason) -> any GameControl {
        guard FileManager.default.isExecutableFile(atPath: layout.launcher.path) else { throw Reason.notInstalled.with(["missing": "launcher"]) }
        let child = ChildProcess()
        let process = Process()
        process.executableURL = layout.launcher
        process.environment = LaunchEnvironment.childEnvironment(environment, inheriting: ProcessInfo.processInfo.environment)
        process.standardInput = alive
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { process in
            child.ended()
            let kind: ExitRecord.Kind = process.terminationReason == .uncaughtSignal ? .signalled : .exited
            exited(ExitRecord(kind: kind, status: process.terminationStatus, at: Date()))
        }
        do {
            try process.run()
        } catch {
            throw Reason.launchFailed.with(["phase": "spawn"])
        }
        child.started(process.processIdentifier)
        return child
    }
}

final class ChildProcess: GameControl {
    private struct State {
        var pid: pid_t?
        var ended = false
    }

    private let state = Mutex(State())

    func started(_ pid: pid_t) {
        state.withLock { state in
            if !state.ended { state.pid = pid }
        }
    }

    func ended() {
        state.withLock { state in
            state.ended = true
            state.pid = nil
        }
    }

    func stop() {
        state.withLock { state in
            if let pid = state.pid { kill(pid, SIGTERM) }
        }
    }

    func holdInput(_ hold: Bool) {}
}
