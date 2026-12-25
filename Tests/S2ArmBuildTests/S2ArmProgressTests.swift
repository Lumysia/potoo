import EngineTools
import PotooBuildHost
import PotooInterface
@testable import S2ArmBuild
import Testing

struct S2ArmProgressTests {
    @Test func theBarFollowsWhatIsStillBeingMade() {
        var progress = S2ArmProgress()
        let taken = [
            #"{"ev":"stage","t":1,"k":4,"n":4,"name":"刷新各阶段"}"#,
            #"{"ev":"say","t":2,"msg":"started"}"#,
            #"{"ev":"progress","t":3,"name":"刷新各阶段","done":4,"total":11,"frac":0.3636}"#,
            #"{"ev":"progress","t":3,"name":"编译着色器库","done":2,"total":5,"frac":0.4000}"#,
            #"{"ev":"progress","t":3,"name":"直连库·翻译与收尾","done":9,"total":9,"frac":1.0000}"#,
            "for a person",
            #"{"ev":"stage_end","t":9,"name":"刷新各阶段","ok":true,"elapsed":8}"#,
        ].map { progress.take($0) }
        #expect(taken.flatMap(\.events) == [
            .stepStarted(name: "building", index: 3, count: 4),
            .stepProgress(EngineStepProgress(work: WorkProgress(done: 4, total: 11))),
            .stepProgress(EngineStepProgress(work: WorkProgress(done: 2, total: 5), detail: "Mac shaders")),
            .stepEnded(StepOutcome(name: "building", ok: true, summary: "", elapsed: .seconds(8))),
        ])
        #expect(taken.compactMap(\.remembered) == ["started"])
        #expect(progress.failure == nil)
    }
}
