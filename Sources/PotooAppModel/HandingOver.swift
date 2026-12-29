import BurrowCore
import Foundation
import Observation
import PotooBurrow

/// Gets what was just sent off this device while the system still lets the app run, and tells the
/// player when some of it stays behind.
@MainActor
public final class HandingOver {
    /// Shorter than the half minute the system usually leaves an app that was left.
    static let patience = Duration.seconds(25)

    public private(set) var isInFront = false
    private let identity: IdentityModel
    private let notices: Notices
    private let hostPeople: BuildHostPeople
    private var known: [ObjectIdentifier: Set<MessageID>] = [:]
    private var told: Set<MessageID> = []
    private var turn = 0

    init(identity: IdentityModel, notices: Notices, hostPeople: BuildHostPeople) {
        self.identity = identity
        self.notices = notices
        self.hostPeople = hostPeople
    }

    func follow() async {
        for await _ in Observations({ self.identity.burrow.map(ObjectIdentifier.init) }) {
            await prepare()
        }
    }

    /// Notes what already waited, so that only what comes after it counts as new.
    func prepare() async {
        if let burrow = identity.burrow { _ = await news(on: burrow) }
    }

    /// The app is on screen again, so nothing needs a notification.
    public func comeBack() async {
        isInFront = true
        turn += 1
        for player in known.keys { known[player]?.formUnion(told) }
        told = []
        await notices.withdrawUnsent()
    }

    /// The app left the screen. The notification is planned before the work starts, so it also
    /// comes when the system stops the app early.
    public func leave() async {
        isInFront = false
        turn += 1
        await finish()
    }

    /// Hands over what an answer to a notification or the way out left waiting.
    public func finish() async {
        guard let burrow = identity.burrow else { return }
        let turn = turn
        await tell(await news(on: burrow), after: Self.patience, on: burrow)
        await burrow.handOver()
        let left = await news(on: burrow)
        guard turn == self.turn else { return }
        await tell(left, after: .zero, on: burrow)
        if turn == self.turn, !isInFront { told = left }
    }

    /// The app is quitting; it keeps the player waiting only briefly.
    public func quit() async {
        await identity.burrow?.handOver(within: .seconds(3))
    }

    private func tell(_ messages: Set<MessageID>, after delay: Duration, on burrow: Burrow) async {
        guard !isInFront else { return }
        if messages.isEmpty {
            await notices.withdrawUnsent()
        } else if !messages.isSubset(of: told) {
            await notices.postUnsent(in: Set(messages.map(\.scope)), after: delay, on: burrow)
            if isInFront { await notices.withdrawUnsent() }
        }
    }

    private func news(on burrow: Burrow) async -> Set<MessageID> {
        let waiting = await waiting(on: burrow)
        guard let known = known[ObjectIdentifier(burrow)] else {
            self.known = [ObjectIdentifier(burrow): waiting]
            told = []
            return []
        }
        return waiting.subtracting(known)
    }

    private func waiting(on burrow: Burrow) async -> Set<MessageID> {
        Set(((try? await burrow.conversations.unsent()) ?? []).filter { !hostPeople.contains($0.scope) })
    }
}
