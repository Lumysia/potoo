import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface

struct S2ArmProgress: ScriptProgress {
    private struct Line: Decodable {
        var ev: String
        var name: String?
        var k: Int?
        var n: Int?
        var done: Int64?
        var total: Int64?
        var ok: Bool?
        var elapsed: Int64?
        var msg: String?
    }

    /// Its own names, in the words the app's build steps are translated from.
    private static let steps = ["认游戏": "checking the inputs", "解包": "unpacking", "播种": "prepare", "刷新各阶段": "building"]
    private static let shaders = "Mac shaders"

    private(set) var step = "start"
    private(set) var failure: String?

    mutating func take(_ line: String) -> (events: [EngineBuildEvent], remembered: String?) {
        guard line.first == "{", let line = try? JSONDecoder().decode(Line.self, from: Data(line.utf8)) else { return ([], nil) }
        switch line.ev {
        case "stage":
            step = named(line.name)
            return ([.stepStarted(name: step, index: max(0, (line.k ?? 1) - 1), count: line.n ?? 0)], nil)
        case "stage_end":
            return ([.stepEnded(StepOutcome(name: named(line.name), ok: line.ok ?? true, summary: "", elapsed: .seconds(line.elapsed ?? 0)))], nil)
        case "progress":
            guard let done = line.done, let total = line.total, done < total else { return ([], nil) }
            let detail = named(line.name) == step ? nil : Self.shaders
            return ([.stepProgress(EngineStepProgress(work: WorkProgress(done: done, total: total), detail: detail))], nil)
        case "result":
            failure = line.ok == true ? nil : line.msg ?? "failed"
            return ([], nil)
        default:
            return ([], line.msg)
        }
    }

    private func named(_ name: String?) -> String {
        name.map { Self.steps[$0] ?? $0 } ?? step
    }
}
