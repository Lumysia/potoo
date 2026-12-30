import EngineTools
import Foundation
import PotooBuildHost

/// Reads the steps the port's script announces, each as `==> <what it does>`.
struct TribesPadProgress: ScriptProgress {
    private struct Step {
        var starts: String
        var name: String
        /// How long it takes on a runner, to show how far the build is.
        var seconds: Double
    }

    private static let packing = Step(starts: "", name: "packing", seconds: 30)
    private static let steps = [
        Step(starts: "Python environment", name: "tools", seconds: 90),
        Step(starts: "Translating the game", name: "translating", seconds: 390),
        Step(starts: "Libraries for the macOS build tools", name: "runtime", seconds: 300),
        Step(starts: "TribesPad app", name: "app", seconds: 690),
    ]

    /// What the builder does itself once the script is through.
    static var startedPacking: EngineBuildEvent { started(packing, at: steps.count) }

    private(set) var step = "start"
    private(set) var failure: String?
    private var started = ContinuousClock.now

    mutating func take(_ line: String) -> (events: [EngineBuildEvent], remembered: String?) {
        let line = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard line.hasPrefix("==> ") else { return ([], line) }
        let said = line.dropFirst(4)
        guard let index = Self.steps.firstIndex(where: { said.hasPrefix($0.starts) }) else { return ([.stepProgress(EngineStepProgress(detail: String(said)))], line) }
        let ended = end()
        step = Self.steps[index].name
        started = .now
        return (ended + [Self.started(Self.steps[index], at: index)], line)
    }

    private static func started(_ step: Step, at index: Int) -> EngineBuildEvent {
        let whole = (steps + [packing]).reduce(0) { $0 + $1.seconds }, before = steps[..<index].reduce(0) { $0 + $1.seconds }
        return .stepStarted(name: step.name, index: index, count: steps.count + 1, share: before / whole ... (before + step.seconds) / whole)
    }

    mutating func end() -> [EngineBuildEvent] {
        defer { step = "start" }
        return step == "start" ? [] : [.stepEnded(StepOutcome(name: step, ok: true, summary: "", elapsed: ContinuousClock.now - started))]
    }
}
