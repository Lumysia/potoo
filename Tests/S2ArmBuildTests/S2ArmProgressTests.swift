import EngineTools
@testable import PotooBuildHost
import PotooInterface
@testable import S2ArmBuild
import Testing

struct S2ArmProgressTests {
    /// The counters of a real build with nothing cached, each where it changed.
    private static let recorded: [(at: Int, changed: [(name: String, done: Int, total: Int)])] = [
        (31, [("刷新各阶段", 4, 11), ("直连库·两张表", 6866, 19538)]),
        (61, [("直连库·两张表", 19538, 19538), ("直连库·编批库（MB）", 406, 3576)]),
        (92, [("直连库·编批库（MB）", 816, 3576)]),
        (123, [("直连库·编批库（MB）", 1231, 3576)]),
        (153, [("直连库·编批库（MB）", 1702, 3576)]),
        (184, [("直连库·编批库（MB）", 2149, 3576)]),
        (214, [("直连库·编批库（MB）", 2791, 3576)]),
        (245, [("直连库·编批库（MB）", 3288, 3576)]),
        (275, [("直连库·编批库（MB）", 3576, 3576), ("直连库·顶点补齐变体", 496, 7335)]),
        (306, [("直连库·顶点补齐变体", 3632, 7335)]),
        (336, [("直连库·顶点补齐变体", 6856, 7335)]),
        (366, [("直连库·顶点补齐变体", 7335, 7335), ("直连库·拉取库", 6400, 7335)]),
        (396, [("刷新各阶段", 6, 11), ("直连库·拉取库", 7335, 7335)]),
        (427, [("直连库·拉取基础管线", 1015, 32192)]),
        (457, [("直连库·拉取基础管线", 2342, 32192)]),
        (487, [("直连库·拉取基础管线", 3799, 32192)]),
        (517, [("直连库·拉取基础管线", 5271, 32192)]),
        (638, [("直连库·拉取基础管线", 10276, 32192)]),
        (759, [("直连库·拉取基础管线", 15293, 32192)]),
        (879, [("直连库·拉取基础管线", 19205, 32192)]),
        (1000, [("直连库·拉取基础管线", 23171, 32192)]),
        (1121, [("直连库·拉取基础管线", 26993, 32192)]),
        (1241, [("直连库·拉取基础管线", 30525, 32192)]),
        (1302, [("直连库·拉取基础管线", 31793, 32192)]),
    ]
    private static let end = 1324

    /// Every report repeats the counters of all the earlier ones, as S2Arm's do.
    private static func reports() -> [(at: Int, lines: [String])] {
        var seen: [(name: String, done: Int, total: Int)] = []
        return recorded.map { at, changed in
            for counter in changed {
                if let index = seen.firstIndex(where: { $0.name == counter.name }) { seen[index] = counter } else { seen.append(counter) }
            }
            return (at, seen.map { #"{"ev":"progress","t":\#(at),"name":"\#($0.name)","done":\#($0.done),"total":\#($0.total)}"# })
        }
    }

    private static func stage(_ name: String, _ index: Int, at: Int) -> String {
        #"{"ev":"stage","t":\#(at),"k":\#(index),"n":4,"name":"\#(name)"}"#
    }

    private static let opening = [stage("认游戏", 1, at: 0), stage("解包", 2, at: 1), stage("播种", 3, at: 1), stage("刷新各阶段", 4, at: 1)]

    @Test func theBarFollowsTheTimeARealBuildTakes() {
        var progress = S2ArmProgress(), overall = OverallProgress()
        var place: (index: Int, count: Int, share: ClosedRange<Double>?) = (0, 0, nil), bar = 0.0
        func follow(_ line: String) {
            for event in progress.take(line).events {
                switch event {
                case let .stepStarted(_, index, count, share):
                    place = (index, count, share)
                    bar = overall.reach(job: "job", index: index, count: count, share: share, part: nil, fraction: nil) ?? 0
                case let .stepProgress(step):
                    bar = overall.reach(job: "job", index: place.index, count: place.count, share: place.share, part: step.detail, fraction: step.work?.fraction) ?? 0
                default: break
                }
            }
        }
        for line in Self.opening { follow(line) }
        for (at, lines) in Self.reports() {
            for line in lines { follow(line) }
            #expect(abs(bar - Double(at) / Double(Self.end)) < 0.07, "at \(at)")
        }
    }

    @Test func onlyTheCounterStillRunningIsReported() {
        var progress = S2ArmProgress()
        var names: [String] = [], left: [Duration] = []
        for event in (Self.opening + Self.reports().flatMap(\.lines)).flatMap({ progress.take($0).events }) {
            if case let .stepStarted(name, _, _, _) = event { names.append(name) }
            if case let .stepProgress(step) = event, let remaining = step.remaining, names.last == "pipelines" { left.append(remaining) }
        }
        #expect(names == ["checking the inputs", "unpacking", "prepare", "Mac shaders", "Mac shaders", "Mac shaders", "pipelines"])
        #expect(left.first.map { $0 > .seconds(500) && $0 < .seconds(900) } == true)
        #expect(left.last.map { $0 < .seconds(20) } == true)
    }

    @Test func aBuildThatFindsEverythingCachedGoesStraightToPacking() {
        var progress = S2ArmProgress()
        let events = (Self.opening + [#"{"ev":"result","t":9,"ok":true}"#]).flatMap { progress.take($0).events }
        #expect(events.last == .stepEnded(StepOutcome(name: "prepare", ok: true, summary: "", elapsed: .seconds(8))))
        #expect(progress.failure == nil)
    }

    @Test func aFailedBuildNamesTheStepItWasOn() {
        var progress = S2ArmProgress()
        let lines = Self.opening + [#"{"ev":"say","t":2,"msg":"started"}"#, "for a person", #"{"ev":"result","t":9,"ok":false,"msg":"no space"}"#]
        let taken = lines.map { progress.take($0) }
        #expect(taken.last?.events == [.stepEnded(StepOutcome(name: "prepare", ok: false, summary: "", elapsed: .seconds(8)))])
        #expect(taken.compactMap(\.remembered) == ["started"])
        #expect(progress.failure == "no space")
        #expect(progress.step == "prepare")
    }
}
