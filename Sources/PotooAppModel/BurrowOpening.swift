import BurrowCore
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

    /// Returns once nothing opens any more, so that what was opened can be closed.
    public func end() async {
        hasEnded = true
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
