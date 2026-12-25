#if os(macOS) || os(Linux)
import Foundation
import PotooInterface
import Synchronization

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

struct ChildProcessStarter: GameStarter {
    let runsInThisProcess = false

    func start(_ layout: GameLayout, environment: [String: String], alive: FileHandle, overlayRequested: @escaping @Sendable () -> Void, exited: @escaping @Sendable (ExitRecord) -> Void) async throws(Reason) -> any GameControl {
        guard FileManager.default.isExecutableFile(atPath: layout.launcher.path) else { throw Reason.notInstalled.with(["missing": "launcher"]) }
        let child = ChildProcess(control: environment[LaunchEnvironment.Switch.control.rawValue].map(ControlSocket.init(path:)))
        let process = Process()
        process.executableURL = layout.launcher
        process.environment = LaunchEnvironment.childEnvironment(environment, inheriting: ProcessInfo.processInfo.environment)
        process.standardInput = alive
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { process in
            child.ended()
            child.control?.remove()
            let kind: ExitRecord.Kind = process.terminationReason == .uncaughtSignal ? .signalled : .exited
            exited(ExitRecord(kind: kind, status: process.terminationStatus, at: Date()))
        }
        do {
            try process.run()
        } catch {
            throw Reason.launchFailed.with(["phase": "spawn", "error": GameProcess.cause(of: error)])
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
    let control: ControlSocket?

    init(control: ControlSocket?) {
        self.control = control
    }

    func command(_ line: String, patience: Duration) async -> String? {
        await control?.ask(line, patience: patience)
    }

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

    var processID: Int32? {
        state.withLock { $0.pid }
    }
}
#endif
