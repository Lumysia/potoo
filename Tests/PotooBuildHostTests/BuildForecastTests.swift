import Foundation
import PotooInterface
import Testing
@testable import PotooBuildHost

@Suite struct BuildForecastTests {
    static let game: TitleID = "0100000000010000", other: TitleID = "0100000000020000"

    static func past(_ title: TitleID, unpack: Double, shaders: Double) -> BuildForecast.Past {
        .init(title: title, steps: [.init("unpack v65536", unpack), .init("iOS shaders", shaders), .init("game framework", 20)])
    }

    @Test func aFirstBuildIsToldFromOtherFirstBuildsAndALaterOneFromLaterOnes() {
        let others = [Self.past(Self.other, unpack: 1, shaders: 2), Self.past(Self.other, unpack: 60, shaders: 600)]
        #expect(BuildForecast(title: Self.game, past: others).remaining(in: "unpack v131072", after: .seconds(10), pace: nil, fraction: 0) == .seconds(50 + 620))
        #expect(BuildForecast(title: Self.other, past: others).remaining(in: "unpack v65536", after: .zero, pace: nil, fraction: 0) == .seconds(1 + 22))
        #expect(BuildForecast(title: Self.game, past: others + [Self.past(Self.game, unpack: 40, shaders: 900)]).remaining(in: "iOS shaders", after: .zero, pace: nil, fraction: 0) == .seconds(2 + 20))
    }

    @Test func aStepIsToldFromItsPaceAndOneThatRunsLateStillHasTimeLeft() {
        let forecast = BuildForecast(title: Self.game, past: [Self.past(Self.other, unpack: 60, shaders: 600)])
        #expect(forecast.remaining(in: "iOS shaders", after: .seconds(10), pace: .seconds(3000), fraction: 0.1) == .seconds(3020))
        #expect(forecast.remaining(in: "iOS shaders", after: .seconds(500), pace: .seconds(20), fraction: 0.75) == .seconds(20 + 20 + 20))
        #expect(forecast.remaining(in: "game framework", after: .seconds(100), pace: nil, fraction: 0) == .seconds(20))
        #expect(forecast.remaining(in: "a new step", after: .zero, pace: .seconds(9), fraction: 0) == .seconds(9))
        #expect(forecast.remaining(in: "a new step", after: .zero, pace: nil, fraction: 0) == nil)
    }

    @Test func aWholeBuildLeavesOutShadersThatStayAndCountsThoseMadeAgain() {
        func past(shaders: Double) -> BuildForecast.Past {
            .init(title: Self.game, steps: [.init("unpack v65536", 10), .init("Mac shaders", shaders, makesShaders: true), .init("Mac app", 30)])
        }
        let builds = [past(shaders: 1), past(shaders: 2700)]
        #expect(BuildForecast(title: Self.game, past: builds, shaders: .kept).whole == .seconds(40))
        #expect(BuildForecast(title: Self.game, past: builds, shaders: .remade).whole == .seconds(2740))
        #expect(BuildForecast(title: Self.game, past: [past(shaders: 2700)], shaders: .kept).remaining(in: "unpack v131072", after: .seconds(4), pace: nil, fraction: 0) == .seconds(36))
        #expect(BuildForecast(title: Self.game).whole == nil)
    }

    @Test("what comes from the cache is no pace", arguments: [0, 8]) func cachedWorkIsNoPace(burstAt: Int) throws {
        var pace = StepPace()
        let start = ContinuousClock.now
        var done: Int64 = 0
        for second in 0 ... 120 {
            done += second == burstAt + 1 ? 5504 : 16
            pace.count(WorkProgress(done: done, total: 56_381), in: "compiling", at: start + .seconds(second))
            guard second >= burstAt + 20 else { continue }
            let left = try #require(pace.remaining(at: start + .seconds(second))).seconds, real = Double(56_381 - done) / 16
            #expect(abs(left - real) < real / 20, "at \(second)")
        }
    }

    @Test("a cache that takes a while to count out is no pace either") func reusedWorkIsLeftOut() throws {
        var pace = StepPace()
        let start = ContinuousClock.now
        var done: Int64 = 0
        for second in 0 ... 60 {
            done += done < 10_663 ? 711 : 20
            pace.count(WorkProgress(done: done, total: 56_381), reused: 10_663, in: "compiling", at: start + .seconds(second))
            guard let left = pace.remaining(at: start + .seconds(second)) else {
                #expect(second < 25)
                continue
            }
            #expect(abs(left.seconds - Double(56_381 - done) / 20) < 120, "at \(second)")
        }
        #expect(pace.remaining(at: start + .seconds(60)) != nil)
    }

    @Test func aStepsFirstPaceIsShownAtOnce() {
        var shown = SteadyTimeLeft()
        let start = ContinuousClock.now
        #expect(shown.follow(.seconds(600), at: start) == .seconds(600))
        #expect(shown.follow(.seconds(2400), isPaced: true, at: start + .seconds(2)) == .seconds(2400))
        #expect(shown.follow(.seconds(600), isPaced: true, at: start + .seconds(4)).map { $0 > .seconds(2000) } == true)
    }

    @Test func aCountThatStandsStillTakesLongerAndANewPartStartsAnew() throws {
        var pace = StepPace()
        let start = ContinuousClock.now
        for second in 0 ... 20 { pace.count(WorkProgress(done: Int64(second), total: 100), in: "a", at: start + .seconds(second)) }
        let moving = try #require(pace.remaining(at: start + .seconds(20))), still = try #require(pace.remaining(at: start + .seconds(60)))
        #expect(moving == .seconds(80) && still > .seconds(200))
        pace.count(WorkProgress(done: 0, total: 10), in: "b", at: start + .seconds(61))
        #expect(pace.remaining(at: start + .seconds(61)) == nil)
    }

    @Test func theTimeNeverLeavesAndFollowsAChangeSlowly() throws {
        var shown = SteadyTimeLeft()
        let start = ContinuousClock.now
        func at(_ second: Int, _ left: Int?) -> Duration? { shown.follow(left.map { .seconds($0) }, at: start + .seconds(second)) }
        #expect(at(0, nil) == nil)
        #expect(at(0, 180) == .seconds(180))
        let next = try #require(at(2, 3000))
        #expect(next > .seconds(180) && next < .seconds(600))
        for second in stride(from: 4, through: 90, by: 2) { _ = at(second, 3000 - second) }
        let settled = try #require(at(100, nil))
        #expect(abs(settled.seconds - 2900) < 60)
        #expect(at(9000, nil) == .seconds(1))
    }
}
