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

    private static let steps = [
        Step(starts: "Python environment", name: "tools", seconds: 90),
        Step(starts: "Translating the game", name: "translating", seconds: 390),
        Step(starts: "Libraries for the macOS build tools", name: "runtime", seconds: 300),
        Step(starts: "TribesPad app", name: "app", seconds: 690),
        Step(starts: "Package", name: "packing", seconds: 30),
    ]

    private(set) var step = "start"
    private(set) var failure: String?
    private var started = ContinuousClock.now

    mutating func take(_ line: String) -> (events: [EngineBuildEvent], remembered: String?) {
        let line = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard line.hasPrefix("==> ") else { return ([], line) }
        let said = line.dropFirst(4)
        guard let index = Self.steps.firstIndex(where: { said.hasPrefix($0.starts) }) else { return ([.stepProgress(EngineStepProgress(detail: String(said)))], line) }
        let whole = Self.steps.reduce(0) { $0 + $1.seconds }, before = Self.steps[..<index].reduce(0) { $0 + $1.seconds }
        let ended = finish()
        step = Self.steps[index].name
        started = .now
        return (ended + [.stepStarted(name: step, index: index, count: Self.steps.count, share: before / whole ... (before + Self.steps[index].seconds) / whole)], line)
    }

    private func finish() -> [EngineBuildEvent] {
        step == "start" ? [] : [.stepEnded(StepOutcome(name: step, ok: true, summary: "", elapsed: ContinuousClock.now - started))]
    }
}
