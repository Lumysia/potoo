import BurrowCore
import Foundation
import PotooInterface

/// How often a short-lived status is said again, well within the shortest expiry any kind gives (60 seconds).
public enum StatusFreshness {
    public static let interval: Duration = .seconds(25)
}

/// One short-lived status this device shows: said again while it holds, and again when Burrow
/// didn't take it, a withdrawal included. Letting go of it stops that.
public actor KeptStatus<Value: Storable> {
    private let kind: StatusKind<Value>
    private let data: AppData
    private let interval: Duration
    private let rounds = Rounds()
    private let log = Log("status")
    private var value: Value?
    private var isTaken = false
    private var keeper: Task<Void, Never>?

    public init(_ kind: StatusKind<Value>, in data: AppData, every interval: Duration = StatusFreshness.interval) {
        self.kind = kind
        self.data = data
        self.interval = interval
    }

    deinit {
        keeper?.cancel()
    }

    /// Shows `value` from now on, or nothing with nil. Returns whether that was news to Burrow;
    /// the first call always is, since an earlier run may have left its status.
    @discardableResult
    public func show(_ value: Value?) async -> Bool {
        guard value != self.value || !isTaken else { return false }
        self.value = value
        isTaken = false
        await publish()
        return isTaken
    }

    private func publish() async {
        await rounds.run {
            let current = value
            do throws(BurrowError) {
                try await data.publish(current, as: kind)
                if current == value { isTaken = true }
            } catch {
                log.problem("kind=\(kind.descriptor.name.rawValue) phase=publish reason=\(Reason(burrow: error).logged)")
            }
        }
        if value == nil, isTaken {
            keeper?.cancel()
            keeper = nil
        } else if keeper == nil {
            keep()
        }
    }

    private func keep() {
        keeper = Task { [weak self, interval] in
            while true {
                do { try await Task.sleep(for: interval) } catch { return }
                guard let self else { return }
                await publish()
            }
        }
    }
}
