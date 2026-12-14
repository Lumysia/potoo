import Foundation
import Observation
import class BurrowCore.Burrow
import enum BurrowCore.BurrowError
import struct BurrowCore.Moment
import enum BurrowCore.MomentAudience
import enum BurrowCore.PersonName

@Observable
public final class MomentsModel {
    public let burrow: Burrow
    public var failure: BurrowError?

    public init(burrow: Burrow) {
        self.burrow = burrow
    }

    public var moments: [Moment] { burrow.moments.feed.moments }

    public func name(of moment: Moment) -> PersonName {
        burrow.friends.directory.name(of: moment.author)
    }

    public func isLiked(_ moment: Moment) -> Bool {
        moment.likes.contains(burrow.identity.me)
    }

    public func toggleLike(_ moment: Moment) async {
        await run { () async throws(BurrowError) in try await self.burrow.moments.setLiked(!self.isLiked(moment), moment.id) }
    }

    public func comment(_ text: String, on moment: Moment) async {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        await run { () async throws(BurrowError) in try await self.burrow.moments.comment(text, on: moment.id) }
    }

    public func post(_ text: String) async -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        let everyone = MomentAudience.friends(Set(burrow.friends.directory.friends.map(\.id)))
        await run { () async throws(BurrowError) in _ = try await self.burrow.moments.post(text, attachments: [], to: everyone) }
        return failure == nil
    }

    public func loadOlder() async {
        await run { () async throws(BurrowError) in try await self.burrow.moments.feed.loadOlder() }
    }

    private func run(function: String = #function, _ action: () async throws(BurrowError) -> Void) async {
        if case .failure(let error) = await outcome(function: function, action) { failure = error }
    }
}
