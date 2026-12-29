import PotooInterface
import PotooSystem
import Testing

@Suite struct LaunchdJobsTests {
    @Test func onlyTheAgentsOwnJobsAreFoundWhateverBuildRegisteredThem() {
        let potoo = HostApp.potoo.agent, small = HostApp.buildHost.agent
        let list = "PID\tStatus\tLabel\n-\t78\t\(potoo)\n412\t0\t\(potoo).5f0c\n9\t0\t\(small).77aa\n8\t0\tapplication.\(potoo).1\n7\t0\t\(potoo)-other\n"
        #expect(LaunchdJobs.labels(in: list, of: potoo) == [potoo, potoo + ".5f0c"])
        #expect(LaunchdJobs.labels(in: list, of: small) == [small + ".77aa"])
        #expect(LaunchdJobs.labels(in: "", of: potoo).isEmpty)
    }
}
