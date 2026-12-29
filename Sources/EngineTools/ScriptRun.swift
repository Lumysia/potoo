import Foundation
import PotooBuildHost
import PotooInterface
import Subprocess
import Synchronization
#if canImport(System)
import System
#else
import SystemPackage
#endif

public protocol ScriptProgress: Sendable {
    var step: String { get }
    var failure: String? { get }

    mutating func take(_ line: String) -> (events: [EngineBuildEvent], remembered: String?)
}

extension ScriptProgress {
    public var failure: String? { nil }
}

public enum ScriptRun {
    public struct Result: Sendable {
        public var tail: [String]
    }

    static let tailLength = 20
    static let stopSignals: Set<Int32> = [SIGHUP, SIGINT, SIGTERM]

    public static func run(python: String, arguments: [String], in folder: URL, environment: ToolEnvironment, progress: some ScriptProgress, events: @escaping @Sendable (EngineBuildEvent) -> Void) async throws(EngineFailure) -> Result {
        var options = PlatformOptions()
        options.processGroupID = 0
        options.teardownSequence = [.gracefulShutDown(toProcessGroup: true, allowedDurationToNextStep: .seconds(10))]
        let group = Mutex<pid_t?>(nil)
        defer { group.withLock { if let started = $0 { kill(-started, SIGKILL) } } }
        let reader = ScriptReader(progress)
        let execution: ExecutionResult<Void, SequenceOutput, StringOutput<UTF8>>
        do {
            execution = try await Subprocess.run(
                .path(FilePath(python)),
                arguments: Arguments(arguments),
                environment: .custom(Dictionary(uniqueKeysWithValues: environment.all.merging(["PYTHONUNBUFFERED": "1"]) { $1 }.map { (Environment.Key(rawValue: $0.key)!, $0.value) })),
                workingDirectory: FilePath(folder.path),
                platformOptions: options,
                input: .none,
                output: .sequence,
                error: .string(limit: 1 << 20)
            ) { execution in
                group.withLock { $0 = execution.processIdentifier.value }
                for try await line in execution.standardOutput.strings() {
                    for event in reader.read(line) { events(event) }
                }
            }
        } catch is CancellationError {
            throw EngineFailure(step: reader.currentStep, logTail: reader.tail, reason: .cancelled)
        } catch {
            if Task.isCancelled { throw EngineFailure(step: reader.currentStep, logTail: reader.tail, reason: .cancelled) }
            throw EngineFailure(step: reader.currentStep, logTail: reader.tail, reason: Reason.unexpected.with(["error": String(describing: error)]))
        }
        let stderrTail = execution.standardError.split(separator: "\n").suffix(tailLength).map(String.init)
        switch execution.terminationStatus {
        case .exited(0):
            return Result(tail: reader.tail)
        case _ where Task.isCancelled, .exited(129), .exited(130), .exited(143):
            throw EngineFailure(step: reader.currentStep, logTail: reader.tail + stderrTail, reason: .cancelled)
        case .signaled(let signal) where stopSignals.contains(signal):
            throw EngineFailure(step: reader.currentStep, logTail: reader.tail + stderrTail, reason: .cancelled)
        case .signaled(let signal):
            throw EngineFailure(step: reader.currentStep, logTail: reader.tail + stderrTail, reason: Reason.buildFailed.with(["signal": "\(signal)"]))
        case .exited(let code):
            throw EngineFailure(step: reader.currentStep, logTail: reader.tail + stderrTail, reason: Reason.buildFailed.with(["exit": "\(code)", "error": reader.failure].compactMapValues { $0 }))
        }
    }
}

final class ScriptReader<Progress: ScriptProgress>: Sendable {
    private struct State {
        var progress: Progress
        var lines: [String] = []
    }

    private let state: Mutex<State>

    init(_ progress: Progress) {
        state = Mutex(State(progress: progress))
    }

    var tail: [String] { state.withLock { $0.lines } }
    var currentStep: String { state.withLock { $0.progress.step } }
    var failure: String? { state.withLock { $0.progress.failure } }

    func read(_ line: String) -> [EngineBuildEvent] {
        state.withLock { state in
            let (events, remembered) = state.progress.take(line)
            if let remembered, !remembered.isEmpty { state.lines = Array((state.lines + [remembered]).suffix(ScriptRun.tailLength)) }
            return events
        }
    }
}
