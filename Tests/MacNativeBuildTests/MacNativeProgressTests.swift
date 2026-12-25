import EngineTools
@testable import MacNativeBuild
import PotooBuildHost
import PotooInterface
import Testing

struct MacNativeProgressTests {
    @Test func aStageToldOfAgainGoesOnAndTheNextOneEndsIt() {
        var progress = MacNativeProgress()
        let events = [
            #"{"event": "plan", "t": 1.0}"#,
            #"{"event": "stage", "t": 2.0, "index": 1, "total": 4, "name": "code", "text": "rewriting sdk"}"#,
            #"{"event": "stage", "t": 4.0, "index": 1, "total": 4, "name": "code", "text": "rewriting main"}"#,
            #"{"event": "progress", "t": 5.0, "step_done": 5, "step_total": 10, "step_left": 2}"#,
            #"{"event": "stage", "t": 7.0, "index": 2, "total": 4, "name": "data", "text": ""}"#,
            "not json",
            #"{"event": "done", "t": 8.0, "ok": false, "message": "the disk is full"}"#,
        ].flatMap { progress.take($0).events }
        let code: ClosedRange<Double> = 0 ... 55.0 / 928, data: ClosedRange<Double> = 55.0 / 928 ... 159.0 / 928
        let expected: [EngineBuildEvent] = [
            .stepStarted(name: "code", index: 0, count: 4, share: code),
            .stepProgress(EngineStepProgress(detail: "rewriting sdk")),
            .stepProgress(EngineStepProgress(detail: "rewriting main")),
            .stepProgress(EngineStepProgress(work: WorkProgress(done: 5, total: 10), detail: "rewriting main", remaining: .seconds(2))),
            .stepEnded(StepOutcome(name: "code", ok: true, summary: "", elapsed: .seconds(5))),
            .stepStarted(name: "data", index: 1, count: 4, share: data),
            .stepEnded(StepOutcome(name: "data", ok: false, summary: "", elapsed: .seconds(1))),
        ]
        #expect(events == expected)
        #expect(progress.step == "data")
        #expect(progress.failure == "the disk is full")
    }

    @Test func aStageNobodyMeasuredClaimsNoShare() {
        var progress = MacNativeProgress()
        let events = progress.take(#"{"event": "stage", "t": 1.0, "index": 5, "total": 5, "name": "signing", "text": ""}"#).events
        #expect(events == [.stepStarted(name: "signing", index: 4, count: 5)])
    }
}
