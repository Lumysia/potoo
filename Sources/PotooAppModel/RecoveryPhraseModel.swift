import BurrowCore
import Observation
import PotooInterface

@Observable
public final class RecoveryPhraseModel {
    public private(set) var words: [String]?
    public var failure: Reason?

    private let identity: IdentityModel
    private let owner: any OwnerCheck
    @ObservationIgnored private var asking: Task<Void, Never>?

    public init(identity: IdentityModel, owner: any OwnerCheck) {
        self.identity = identity
        self.owner = owner
    }

    public var isOffered: Bool { identity.burrow?.identity.devices.thisDevice?.isKeeper == true }

    public func show(for purpose: String) async {
        guard asking == nil, words == nil, isOffered, let burrow = identity.burrow else { return }
        let task = Task { await ask(burrow, for: purpose) }
        asking = task
        await task.value
        asking = nil
    }

    public func stopAsking() {
        asking?.cancel()
    }

    public func hide() {
        stopAsking()
        words = nil
    }

    private func ask(_ burrow: Burrow, for purpose: String) async {
        let shown = await outcome { [owner] () async throws(Reason) -> RecoveryPhrase in
            try await owner.confirm(for: purpose)
            do throws(BurrowError) {
                return try await burrow.identity.recoveryPhrase()
            } catch {
                throw Reason(error)
            }
        }
        guard !Task.isCancelled else { return }
        switch shown {
        case .success(let phrase): words = phrase.words
        case .failure(.cancelled): break
        case .failure(let reason): failure = reason
        }
    }
}
