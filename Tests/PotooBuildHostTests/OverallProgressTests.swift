import PotooInterface
import Testing
@testable import PotooBuildHost

@Suite struct OverallProgressTests {
    @Test func aJobsProgressOnlyGrowsWhateverTheEngineReports() {
        var overall = OverallProgress()
        #expect(overall.reach(job: "one", index: 0, count: 0, fraction: nil) == nil)
        #expect(overall.reach(job: "one", index: 0, count: 4, fraction: 0.5) == 0.125)
        #expect(overall.reach(job: "one", index: 0, count: 4, fraction: 0.1) == 0.125)
        #expect(overall.reach(job: "one", index: 2, count: 4, fraction: nil) == 0.5)
        #expect(overall.reach(job: "one", index: 2, count: 8, fraction: 1) == 0.5)
        #expect(overall.reach(job: "one", index: 0, count: 0, fraction: nil) == 0.5)
        #expect(overall.reach(job: "one", index: 7, count: 8, fraction: 1) == 0.99)
        #expect(overall.reach(job: "two", index: 0, count: 4, fraction: 0) == 0)
    }
}
