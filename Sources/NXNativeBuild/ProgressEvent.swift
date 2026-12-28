import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface

struct ProgressEvent: Decodable, Equatable {
    var ev: String
    var k: Int?
    var n: Int?
    var name: String?
    var step: String?
    var unit: String?
    var est: Bool?
    var done: Double?
    var total: Double?
    var reused: Double?
    var ok: Bool?
    var warn: Bool?
    var summary: String?
    var elapsed: Double?
    var msg: String?
    var version: String?
    var reason: String?

    private enum CodingKeys: String, CodingKey {
        case ev, k, n, name, step, unit, est, done, total, reused, ok, warn, summary, elapsed, msg, version, reason
    }

    static func parse(_ line: String) -> ProgressEvent? {
        guard line.first == "{" else { return nil }
        return try? JSONDecoder().decode(ProgressEvent.self, from: Data(line.utf8))
    }

    var isWorthKeeping: Bool {
        ["[NOTE] ", "[RED] "].contains { msg?.hasPrefix($0) ?? false }
    }
}

struct NXNativeProgress: ScriptProgress {
    private(set) var step = "start"

    mutating func take(_ line: String) -> (events: [EngineBuildEvent], remembered: String?) {
        guard let event = ProgressEvent.parse(line) else { return ([], nil) }
        switch event.ev {
        case "stage":
            step = event.name ?? step
            let started = EngineBuildEvent.stepStarted(name: step, index: max(0, (event.k ?? 1) - 1), count: event.n ?? 0)
            guard let detail = event.step, !detail.isEmpty else { return ([started], nil) }
            return ([started, .stepProgress(EngineStepProgress(detail: detail))], nil)
        case "step", "progress":
            let detail = event.step.flatMap { $0.isEmpty ? nil : $0 }
            let work = event.done.map { WorkProgress(done: Int64($0), total: event.total.map { Int64($0) }) }
            guard detail != nil || work != nil else { return ([], nil) }
            return ([.stepProgress(EngineStepProgress(work: work, reused: Int64(event.reused ?? 0), detail: detail, countsBytes: event.unit == "B", unit: event.unit.flatMap { $0.isEmpty || $0 == "B" ? nil : $0 }, totalIsEstimate: event.est ?? false))], nil)
        case "stage_end":
            let name = event.name ?? step, summary = event.summary ?? ""
            return ([.stepEnded(StepOutcome(name: name, ok: event.ok ?? false, warning: event.warn ?? false, summary: summary, elapsed: .milliseconds(Int64((event.elapsed ?? 0) * 1000))))], "\(name): \(summary)")
        case "say", "shaders_stale":
            let text = event.msg ?? "shaders stale: \(event.reason ?? "")"
            return (event.isWorthKeeping ? [.note(text)] : [], text)
        default:
            return ([], nil)
        }
    }
}
