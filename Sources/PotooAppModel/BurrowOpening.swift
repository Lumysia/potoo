import BurrowCore
import Foundation
import Observation
import PotooInterface

/// A player's Burrow while it opens, which takes seconds on some devices. What is on this device
/// shows meanwhile; what needs the identity waits for `settled`.
@Observable
public final class BurrowOpening {
    public typealias Open = @MainActor () async throws(Reason) -> Opened

    /// Nil while it opens and after it failed.
    public private(set) var opened: Opened?
    public private(set) var failure: Reason?
    @ObservationIgnored private var attempt: Task<Void, Never>?
    @ObservationIgnored private var hasEnded = false
    private let open: Open?
    private var waits: [Wait] = []

    private struct Wait: Identifiable {
        let id = UUID()
        let answer: AsyncStream<Bool>.Continuation
        let canGoOn: Bool
        var isShown = false
    }

    public init(_ opened: Opened) {
        self.opened = opened
        open = nil
    }

    public init(_ open: @escaping Open) {
        self.open = open
        start(open)
    }

    public var ready: Burrow? {
        if case .ready(let burrow)? = opened { burrow } else { nil }
    }

    public var isOpening: Bool { opened == nil && failure == nil }

    /// Returns the Burrow once the opening is over, nil when it failed or none is set up.
    @discardableResult
    public func settled() async -> Burrow? {
        await attempt?.value
        return ready
    }

    public func tryAgain() async {
        if failure != nil, !hasEnded, let open { start(open) }
        await settled()
    }

    /// Whether the player sees that something they asked for waits for the opening.
    public var isWaitShown: Bool { waits.contains(where: \.isShown) }

    /// Whether what the player sees waiting can also go on without the identity.
    public var canGoOn: Bool { waits.filter(\.isShown).allSatisfy(\.canGoOn) }

    /// Waits on screen for something the player asked for, through a failure and until they try
    /// again. Returns false when they gave it up. A wait too short to read isn't shown.
    public func awaited(canGoOn: Bool = false, shownAfter grace: Duration = .milliseconds(300)) async -> Bool {
        guard opened == nil else { return true }
        guard !hasEnded else { return false }
        let (answers, answer) = AsyncStream<Bool>.makeStream()
        let wait = Wait(answer: answer, canGoOn: canGoOn)
        waits.append(wait)
        let watching = Task {
            for await isOpen in Observations({ self.opened != nil }) where isOpen { break }
            answer.yield(true)
        }
        let showing = Task {
            try? await Task.sleep(for: grace)
            guard !Task.isCancelled else { return }
            if let index = waits.firstIndex(where: { $0.id == wait.id }) { waits[index].isShown = true }
        }
        defer {
            watching.cancel()
            showing.cancel()
            waits.removeAll { $0.id == wait.id }
        }
        for await goesOn in answers { return goesOn }
        return false
    }

    /// Answers everything that waits on screen: to go on without the identity, or not at all.
    public func stopWaiting(goingOn: Bool = false) {
        for wait in waits { wait.answer.yield(goingOn && wait.canGoOn) }
    }

    /// Returns once nothing opens any more, so that what was opened can be closed.
    public func end() async {
        hasEnded = true
        stopWaiting()
        await settled()
    }

    private func start(_ open: @escaping Open) {
        failure = nil
        attempt = Task {
            do throws(Reason) {
                opened = try await open()
            } catch {
                failure = error
            }
        }
    }
}
