import Foundation
import PotooBuildHost
import PotooInterface
import Subprocess
#if canImport(System)
import System
#else
import SystemPackage
#endif

enum NSPScript {
    struct Result {
        var tail: [String]
    }

    static let tailLength = 20
    static let stopSignals: Set<Int32> = [SIGHUP, SIGINT, SIGTERM]

    static func run(python: String, script: URL, arguments: [String], in folder: URL, environment: ToolEnvironment, events: @escaping @Sendable (EngineBuildEvent) -> Void) async throws(EngineFailure) -> Result {
        var options = PlatformOptions()
        options.teardownSequence = [.gracefulShutDown(allowedDurationToNextStep: .seconds(10))]
        let reader = StreamReader(events: events)
        let execution: ExecutionResult<Void, SequenceOutput, StringOutput<UTF8>>
        do {
            execution = try await Subprocess.run(
                .path(FilePath(python)),
                arguments: Arguments([script.path] + arguments),
                environment: .custom(Dictionary(uniqueKeysWithValues: environment.all.merging(["PYTHONUNBUFFERED": "1"]) { $1 }.map { (Environment.Key(rawValue: $0.key)!, $0.value) })),
                workingDirectory: FilePath(folder.path),
                platformOptions: options,
                input: .none,
                output: .sequence,
                error: .string(limit: 1 << 20)
            ) { execution in
                for try await line in execution.standardOutput.strings() {
                    reader.read(line)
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
            throw EngineFailure(step: reader.currentStep, logTail: reader.tail + stderrTail, reason: Reason.buildFailed.with(["exit": "\(code)"]))
        }
    }
}

final class StreamReader: @unchecked Sendable {
    private let events: @Sendable (EngineBuildEvent) -> Void
    private let lock = NSLock()
    private var lines: [String] = []
    private var step = "start"

    init(events: @escaping @Sendable (EngineBuildEvent) -> Void) {
        self.events = events
    }

    var tail: [String] { lock.withLock { lines } }
    var currentStep: String { lock.withLock { step } }

    func read(_ line: String) {
        guard let event = ProgressEvent.parse(line) else { return }
        for engineEvent in translate(event) { events(engineEvent) }
    }

    func translate(_ event: ProgressEvent) -> [EngineBuildEvent] {
        lock.withLock {
            switch event.ev {
            case "stage":
                step = event.name ?? step
                let started = EngineBuildEvent.stepStarted(name: step, index: max(0, (event.k ?? 1) - 1), count: event.n ?? 0)
                guard let detail = event.step, !detail.isEmpty else { return [started] }
                return [started, .stepProgress(EngineStepProgress(detail: detail))]
            case "step", "progress":
                let detail = event.step.flatMap { $0.isEmpty ? nil : $0 }
                let work = event.done.map { WorkProgress(done: Int64($0), total: event.total.map { Int64($0) }) }
                guard detail != nil || work != nil else { return [] }
                return [.stepProgress(EngineStepProgress(work: work, detail: detail, countsBytes: event.unit == "B", totalIsEstimate: event.est ?? false, remaining: event.eta.map { .milliseconds(Int64($0 * 1000)) }))]
            case "stage_end":
                let summary = event.summary ?? ""
                remember("\(event.name ?? step): \(summary)")
                return [.stepEnded(StepOutcome(name: event.name ?? step, ok: event.ok ?? false, warning: event.warn ?? false, summary: summary, elapsed: .milliseconds(Int64((event.elapsed ?? 0) * 1000))))]
            case "say", "shaders_stale":
                let text = event.msg ?? "shaders stale: \(event.reason ?? "")"
                remember(text)
                return event.isWorthKeeping ? [.note(text)] : []
            default:
                return []
            }
        }
    }

    private func remember(_ line: String) {
        lines.append(line)
        if lines.count > NSPScript.tailLength { lines.removeFirst(lines.count - NSPScript.tailLength) }
    }
}
