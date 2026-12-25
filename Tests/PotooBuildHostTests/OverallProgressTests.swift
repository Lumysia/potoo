import PotooInterface
import Testing
@testable import PotooBuildHost

final class Overall {
    private var value = OverallProgress()

    func reach(job: BuildJobID, index: Int, count: Int, share: ClosedRange<Double>? = nil, part: String?, fraction: Double?) -> Double? {
        value.reach(job: job, index: index, count: count, share: share, part: part, fraction: fraction)
    }
}

@Suite struct OverallProgressTests {
    @Test func aJobsProgressOnlyGrowsWhateverTheEngineReports() {
        let overall = Overall()
        #expect(overall.reach(job: "one", index: 0, count: 0, part: nil, fraction: nil) == nil)
        #expect(overall.reach(job: "one", index: 0, count: 4, part: nil, fraction: 0.5) == 0.125)
        #expect(overall.reach(job: "one", index: 0, count: 4, part: nil, fraction: 0.1) == 0.125)
        #expect(overall.reach(job: "one", index: 2, count: 4, part: nil, fraction: nil) == 0.5)
        #expect(overall.reach(job: "one", index: 2, count: 8, part: nil, fraction: 1) == 0.5)
        #expect(overall.reach(job: "one", index: 0, count: 0, part: nil, fraction: nil) == 0.5)
        #expect(overall.reach(job: "one", index: 7, count: 8, part: nil, fraction: 1) == 0.99)
        #expect(overall.reach(job: "two", index: 0, count: 4, part: nil, fraction: 0) == 0)
    }

    @Test func aStepTakesTheShareItsEngineMeasured() {
        let overall = Overall()
        #expect(overall.reach(job: "one", index: 2, count: 4, share: 0.02 ... 0.52, part: nil, fraction: nil) == 0.02)
        #expect(overall.reach(job: "one", index: 2, count: 4, share: 0.02 ... 0.52, part: nil, fraction: 0.5) == 0.27)
        #expect(overall.reach(job: "one", index: 3, count: 4, share: 0.52 ... 1, part: nil, fraction: nil) == 0.52)
    }

    @Test func aStepThatChecksItsCacheAndThenCompilesKeepsMovingThroughBoth() throws {
        let overall = Overall()
        func reach(_ part: String?, _ fraction: Double?, index: Int = 6) throws -> Double {
            try #require(overall.reach(job: "one", index: index, count: 9, part: part, fraction: fraction))
        }
        _ = try reach(nil, nil)
        let checked = try reach("cache check", 1)
        #expect(checked < 7.0 / 9)
        let begun = try reach("compiling", 0)
        #expect(begun == checked)
        let halfway = try reach("compiling", 0.5)
        let compiled = try reach("compiling", 1)
        let written = try reach("writing the library image", 1)
        #expect(checked < halfway && halfway < compiled && compiled < written && written < 7.0 / 9)
        #expect(try reach(nil, nil, index: 7) == 7.0 / 9)
    }
}
