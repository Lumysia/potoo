import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface

/// S2Arm names four stages, and nearly all of a build is the last. Its counters tell more, but every
/// report repeats all of them, finished ones too. So the steps here are its stages and then its long
/// counters, in the order they run.
struct S2ArmProgress: ScriptProgress {
    private struct Line: Decodable {
        var ev: String
        var t: Int64?
        var name: String?
        var done: Int64?
        var total: Int64?
        var ok: Bool?
        var msg: String?
    }

    private struct Step {
        /// In the words the app's build steps are translated from.
        var name: String
        var stage: String?
        var counter: String?
        /// What it took in a build with nothing cached; only the proportions matter.
        var seconds: Double
    }

    private static let steps = [
        Step(name: "checking the inputs", stage: "认游戏", seconds: 1),
        Step(name: "unpacking", stage: "解包", seconds: 1),
        Step(name: "prepare", stage: "刷新各阶段", seconds: 30),
        Step(name: "Mac shaders", counter: "直连库·编批库（MB）", seconds: 245),
        Step(name: "Mac shaders", counter: "直连库·顶点补齐变体", seconds: 90),
        Step(name: "Mac shaders", counter: "直连库·拉取库", seconds: 45),
        Step(name: "pipelines", counter: "直连库·拉取基础管线", seconds: 910),
        Step(name: "packing", seconds: 10),
    ]

    /// The builder's own step, after the engine is done.
    static let packing = start(of: steps.count - 1)

    private(set) var failure: String?
    private var current: Int?
    private var began: Int64 = 0
    private var counted: (done: Int64, at: Int64)?

    var step: String { current.map { Self.steps[$0].name } ?? "start" }

    mutating func take(_ line: String) -> (events: [EngineBuildEvent], remembered: String?) {
        guard line.first == "{", let line = try? JSONDecoder().decode(Line.self, from: Data(line.utf8)) else { return ([], nil) }
        let time = line.t ?? began
        switch line.ev {
        case "stage":
            return (Self.steps.firstIndex { $0.stage == line.name }.map { move(to: $0, at: time) } ?? [], nil)
        case "progress":
            guard let done = line.done, let total = line.total, done < total, let index = Self.steps.firstIndex(where: { $0.counter == line.name }), index >= current ?? 0 else { return ([], nil) }
            let moved = move(to: index, at: time)
            let work = EngineStepProgress(work: WorkProgress(done: done, total: total), remaining: remaining(after: done, of: total, at: time))
            return (moved + [.stepProgress(work)], nil)
        case "result":
            failure = line.ok == true ? nil : line.msg ?? "failed"
            return (end(at: time, ok: failure == nil), nil)
        default:
            return ([], line.msg)
        }
    }

    private static func start(of index: Int) -> EngineBuildEvent {
        let whole = steps.reduce(0) { $0 + $1.seconds }
        let before = steps[..<index].reduce(0) { $0 + $1.seconds }
        return .stepStarted(name: steps[index].name, index: index, count: steps.count, share: before / whole ... (before + steps[index].seconds) / whole)
    }

    private mutating func move(to index: Int, at time: Int64) -> [EngineBuildEvent] {
        guard index != current else { return [] }
        let ended = end(at: time, ok: true)
        current = index
        began = time
        counted = nil
        return ended + [Self.start(of: index)]
    }

    private func end(at time: Int64, ok: Bool) -> [EngineBuildEvent] {
        current == nil ? [] : [.stepEnded(StepOutcome(name: step, ok: ok, summary: "", elapsed: .seconds(time - began)))]
    }

    private mutating func remaining(after done: Int64, of total: Int64, at time: Int64) -> Duration? {
        guard let counted else {
            counted = (done, time)
            return nil
        }
        guard done > counted.done, time > counted.at else { return nil }
        return .seconds(Double(total - done) * Double(time - counted.at) / Double(done - counted.done))
    }
}
