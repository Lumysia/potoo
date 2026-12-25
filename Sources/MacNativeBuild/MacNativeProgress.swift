import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface

struct MacNativeProgress: ScriptProgress {
    private struct Line: Decodable {
        var event: String
        var t: Double
        var index: Int?
        var total: Int?
        var name: String?
        var text: String?
        var step_done: Int64?
        var step_total: Int64?
        var step_left: Double?
        var ok: Bool?
        var message: String?
    }

    /// What each stage took in a build with nothing cached; only the proportions matter.
    private static let stages: KeyValuePairs = ["code": 55.0, "data": 104, "shaders": 564, "app": 205]

    private(set) var step = "start"
    private(set) var failure: String?
    private var stage: (name: String, started: Double)?
    private var detail: String?

    mutating func take(_ line: String) -> (events: [EngineBuildEvent], remembered: String?) {
        guard line.first == "{", let line = try? JSONDecoder().decode(Line.self, from: Data(line.utf8)) else { return ([], nil) }
        switch line.event {
        case "stage":
            detail = line.text.flatMap { $0.isEmpty ? nil : $0 }
            let doing = detail.map { [EngineBuildEvent.stepProgress(EngineStepProgress(detail: $0))] } ?? []
            guard line.name != stage?.name else { return (doing, detail) }
            let ended = end(at: line.t, ok: true)
            step = line.name ?? step
            stage = (step, line.t)
            return (ended + [.stepStarted(name: step, index: max(0, (line.index ?? 1) - 1), count: line.total ?? 0, share: Self.share(of: step))] + doing, detail)
        case "progress":
            guard let done = line.step_done, let total = line.step_total else { return ([], nil) }
            return ([.stepProgress(EngineStepProgress(work: WorkProgress(done: done, total: total), detail: detail, remaining: line.step_left.map { .milliseconds(Int64($0 * 1000)) }))], nil)
        case "done":
            failure = line.ok == true ? nil : line.message ?? "failed"
            return (end(at: line.t, ok: line.ok ?? false), failure)
        default:
            return ([], line.text)
        }
    }

    private static func share(of stage: String) -> ClosedRange<Double>? {
        guard let index = stages.firstIndex(where: { $0.key == stage }) else { return nil }
        let seconds = stages.map(\.value), whole = seconds.reduce(0, +), before = seconds[..<index].reduce(0, +)
        return before / whole ... (before + seconds[index]) / whole
    }

    private mutating func end(at time: Double, ok: Bool) -> [EngineBuildEvent] {
        guard let stage else { return [] }
        self.stage = nil
        return [.stepEnded(StepOutcome(name: stage.name, ok: ok, summary: "", elapsed: .milliseconds(Int64((time - stage.started) * 1000))))]
    }
}
