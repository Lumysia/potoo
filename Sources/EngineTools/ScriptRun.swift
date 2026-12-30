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
    /// What there is to say once the script has done its work.
    mutating func end() -> [EngineBuildEvent]
}

extension ScriptProgress {
    public var failure: String? { nil }

    public mutating func end() -> [EngineBuildEvent] { [] }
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
        let execution: ExecutionResult<[String], SequenceOutput, SequenceOutput>
        do {
            execution = try await Subprocess.run(
                .path(FilePath(python)),
                arguments: Arguments(arguments),
                environment: .custom(Dictionary(uniqueKeysWithValues: environment.all.merging(["PYTHONUNBUFFERED": "1"]) { $1 }.map { (Environment.Key(rawValue: $0.key)!, $0.value) })),
                workingDirectory: FilePath(folder.path),
                platformOptions: options,
                input: .none,
                output: .sequence,
                error: .sequence
            ) { execution in
                group.withLock { $0 = execution.processIdentifier.value }
                async let problems = last(of: execution.standardError)
                for try await line in execution.standardOutput.strings(bufferingPolicy: .unbounded) {
                    for event in reader.read(line) { events(event) }
                }
                return try await problems
            }
        } catch is CancellationError {
            throw EngineFailure(step: reader.currentStep, logTail: reader.tail, reason: .cancelled)
        } catch {
            if Task.isCancelled { throw EngineFailure(step: reader.currentStep, logTail: reader.tail, reason: .cancelled) }
            throw EngineFailure(step: reader.currentStep, logTail: reader.tail, reason: Reason.unexpected.with(["error": String(describing: error)]))
        }
        let stderrTail = execution.closureResult
        switch execution.terminationStatus {
        case .exited(0):
            for event in reader.end() { events(event) }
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

    private static func last(of output: SubprocessOutputSequence) async throws -> [String] {
        var lines: [String] = []
        for try await line in output.strings(bufferingPolicy: .unbounded) where !line.isEmpty {
            if lines.count == tailLength { lines.removeFirst() }
            lines.append(line)
        }
        return lines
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

    func end() -> [EngineBuildEvent] { state.withLock { $0.progress.end() } }

    func read(_ line: String) -> [EngineBuildEvent] {
        state.withLock { state in
            let (events, remembered) = state.progress.take(line)
            if let remembered, !remembered.isEmpty { state.lines = Array((state.lines + [remembered]).suffix(ScriptRun.tailLength)) }
            return events
        }
    }
}
