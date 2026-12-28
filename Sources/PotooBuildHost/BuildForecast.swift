import Foundation
import PotooInterface

/// How long a whole build still takes: the running step at its own pace, and the steps to come as
/// long as they took on this host before. A game's first build is told from other games' first
/// builds and a later one from later ones, since a later one finds most of its work in the cache.
/// Whether the engine makes the shaders again decides most of a build's time, so once that is
/// known their steps count as nothing, or as long as they took in builds that made them.
struct BuildForecast: Sendable {
    struct Past: Sendable {
        var title: TitleID
        var steps: [Step]
    }

    struct Step: Sendable {
        var name: String
        var seconds: Double
        var makesShaders: Bool

        init(_ name: String, _ seconds: Double, makesShaders: Bool = false) {
            self.name = BuildForecast.plain(name)
            self.seconds = seconds
            self.makesShaders = makesShaders
        }
    }

    enum Shaders: Sendable {
        case kept, remade, unknown
    }

    static let builds = 5
    private static let fromCache = 5.0

    private let order: [[Past]]
    private let shaders: Shaders

    /// `past` holds the finished builds of one engine and platform, the newest first.
    init(title: TitleID, past: [Past] = [], shaders: Shaders = .unknown) {
        self.shaders = shaders
        var later: [Past] = [], first: [Past] = []
        for (place, build) in past.enumerated() {
            if past[(place + 1)...].contains(where: { $0.title == build.title }) { later.append(build) } else { first.append(build) }
        }
        let isNew = !past.contains { $0.title == title }
        order = isNew ? [first, later] : [later.filter { $0.title == title }, later, first]
    }

    /// The time a build that hasn't begun takes; nil when no build like it is known.
    var whole: Duration? {
        order.joined().first { !$0.steps.isEmpty }.map { .seconds(expected($0.steps[...])) }
    }

    /// `pace` is what the step's count says is left, and `fraction` how much of it is done. A count
    /// can cover only a part of its step, so the time the step took before stands behind it and
    /// fades as the count fills up.
    func remaining(in name: String, after elapsed: Duration, pace: Duration?, fraction: Double) -> Duration? {
        let name = Self.plain(name)
        let before = expected(name).map { $0 - elapsed.seconds }
        guard let now = pace.map({ $0.seconds + max(0, (before ?? 0) - $0.seconds) * (1 - fraction) }) ?? before.map({ max($0, elapsed.seconds / 5) }) else { return nil }
        guard let steps = order.joined().first(where: { $0.steps.contains { $0.name == name } })?.steps,
              let place = steps.lastIndex(where: { $0.name == name }) else { return .seconds(now) }
        return .seconds(now + expected(steps[(place + 1)...]))
    }

    private func expected(_ steps: ArraySlice<Step>) -> Double {
        steps.reduce(0) { $0 + (expected($1.name) ?? $1.seconds) }
    }

    private func expected(_ name: String) -> Double? {
        for builds in order {
            let times = builds.lazy.compactMap { $0.steps.last { $0.name == name } }.compactMap(time(of:)).prefix(Self.builds)
            if !times.isEmpty { return times.reduce(0, +) / Double(times.count) }
        }
        return nil
    }

    private func time(of step: Step) -> Double? {
        switch shaders {
        case .kept where step.makesShaders: 0
        case .remade where step.makesShaders: step.seconds > Self.fromCache ? step.seconds : nil
        default: step.seconds
        }
    }

    private static func plain(_ name: String) -> String {
        name.split(separator: " ").filter { $0.first != "v" || Int64($0.dropFirst()) == nil }.joined(separator: " ")
    }
}

/// The time a count needs to fill up, at its average over the last minutes. What a build takes from
/// its cache is counted at once and is no pace: neither what is there when the count begins nor a
/// stretch many times faster than the usual one is part of the average, and an engine that says how
/// much it reuses has that much counted before the pace begins.
struct StepPace: Sendable {
    static let settling: Duration = .seconds(2), stretch: Duration = .seconds(5), reusing: Duration = .seconds(90)
    private static let stretches = 120, burst = 5.0

    private typealias Mark = (done: Int64, at: ContinuousClock.Instant)

    private var part: String?
    private var began: ContinuousClock.Instant?
    private var isReusing = false
    private var base: Mark?
    private var last: (work: WorkProgress, at: ContinuousClock.Instant)?
    private var closed: [(seconds: Double, count: Double)] = []

    var fraction: Double { last?.work.fraction ?? 0 }

    mutating func count(_ work: WorkProgress?, reused: Int64 = 0, in part: String?, at now: ContinuousClock.Instant) {
        guard let work else {
            if part != self.part { self = StepPace(); self.part = part }
            return
        }
        if part != self.part || work.done < last?.work.done ?? 0 { self = StepPace(); self.part = part }
        last = (work, now)
        let began = self.began ?? now
        self.began = began
        let wasReusing = isReusing
        isReusing = work.done < reused && reused < work.total ?? 0 && now - began < Self.reusing
        guard let base, now - began > Self.settling, !wasReusing, !isReusing else {
            self.base = (work.done, now)
            return
        }
        guard now - base.at >= Self.stretch, work.done > base.done else { return }
        closed = Array((closed + [((now - base.at).seconds, Double(work.done - base.done))]).suffix(Self.stretches))
        self.base = (work.done, now)
    }

    func remaining(at now: ContinuousClock.Instant) -> Duration? {
        guard let last, let base, let total = last.work.total, total > 0 else { return nil }
        var stretches = closed
        let open = (seconds: (now - base.at).seconds, count: Double(last.work.done - base.done))
        if open.seconds >= Self.stretch.seconds { stretches.append(open) }
        let rates = stretches.filter { $0.count > 0 }.map { $0.count / $0.seconds }.sorted()
        guard !rates.isEmpty else { return nil }
        let usual = rates[(rates.count - 1) / 2]
        let paced = stretches.filter { $0.count <= usual * Self.burst * $0.seconds }
        let seconds = paced.reduce(0) { $0 + $1.seconds }, count = paced.reduce(0) { $0 + $1.count }
        return .seconds(Double(max(0, total - last.work.done)) * seconds / count)
    }
}

/// A time left that stays on the screen: it is there from the first estimate on, follows a changed
/// one within a minute instead of at once, and counts down by itself while there is none. Only a
/// step's first measured pace is taken at once, since what stood there before was a guess.
struct SteadyTimeLeft: Sendable {
    static let ease = 20.0

    var isPaced = false
    private var end: ContinuousClock.Instant?
    private var followed: ContinuousClock.Instant?

    mutating func follow(_ remaining: Duration?, isPaced: Bool = false, at now: ContinuousClock.Instant) -> Duration? {
        if let remaining {
            let next = now + remaining
            let share = 1 - exp(-(followed.map { (now - $0).seconds } ?? .infinity) / Self.ease)
            let isFirstPace = isPaced && !self.isPaced
            self.isPaced = self.isPaced || isPaced
            end = isFirstPace ? next : end.map { $0 + .seconds((next - $0).seconds * share) } ?? next
            followed = now
        }
        return end.map { max($0 - now, .seconds(1)) }
    }
}
