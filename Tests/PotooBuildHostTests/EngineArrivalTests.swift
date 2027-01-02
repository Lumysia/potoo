import Foundation
@testable import PotooBuildHost
import PotooInterface
import Testing

struct EngineArrivalTests {
    private let start = Date(timeIntervalSince1970: 0)

    private func described(_ fetching: HostedEngine.Fetching) -> HostEngine {
        HostEngine(traits: EngineTraits(engine: "test", name: "Test", targets: [], buildsOn: []), versions: [], current: nil, arrived: fetching.arrived, total: fetching.total, bytesPerSecond: fetching.bytesPerSecond)
    }

    @Test func theTimeLeftFollowsTheRecentRate() {
        var fetching = HostedEngine.Fetching(commit: "a")
        fetching.take(.begins(100), at: start)
        #expect(described(fetching).timeLeft == nil)
        for second in 1...5 { fetching.take(.arrived(4, moved: 4), at: start.addingTimeInterval(Double(second))) }
        #expect(described(fetching).timeLeft == .seconds(20))
        fetching.take(.arrived(30, moved: 0), at: start.addingTimeInterval(6))
        #expect(fetching.arrived == 50 && fetching.bytesPerSecond == 3)
        for second in 7...20 { fetching.take(.arrived(0, moved: 0), at: start.addingTimeInterval(Double(second))) }
        #expect(described(fetching).timeLeft == nil)
    }

    @Test func aReleaseWithoutSizesSaysOnlyWhatArrived() {
        var fetching = HostedEngine.Fetching(commit: "a")
        fetching.take(.begins(nil), at: start)
        fetching.take(.arrived(40, moved: 40), at: start.addingTimeInterval(4))
        #expect(described(fetching).arrived == 40 && described(fetching).total == nil && described(fetching).timeLeft == nil)
    }
}
