import Foundation
import struct BurrowCore.AppData
import struct BurrowCore.LatestRecords
import GRDB
import PotooBurrow
import PotooInterface

extension SavesModule {
    public func policy(of title: TitleID) async -> SavePolicy {
        ((try? await database.read { db in try SavesTables.policy(of: title, in: db) }) ?? nil) ?? .standard(for: title)
    }

    public func setPolicy(_ policy: SavePolicy) async throws(Reason) {
        guard policy.hasValidConsoleUser else { throw .malformed }
        do {
            try await database.write { db in
                try SavesTables.store(policy, in: db)
                try SavesTables.outbox.write(policy, in: db)
            }
        } catch {
            throw Reason(error)
        }
        hub.send(.changed(policy.title))
        await pump()
    }

    /// Starts syncing title policies through Burrow: hands over what waited and takes in the
    /// person's other devices' choices.
    public func connect(_ data: AppData, as device: String) async {
        burrow = data
        peer = device
        listener?.cancel()
        let changes = data.changes(in: LatestRecords<String, SavePolicy>(SavePolicy.self))
        listener = Task { [weak self] in
            for await _ in changes { await self?.absorbPolicies() }
        }
        await pump()
        await absorbPolicies()
    }

    private func pump() async {
        guard let burrow else { return }
        try? await SavesTables.outbox.pump(database, to: burrow)
    }

    private func absorbPolicies() async {
        guard let burrow,
              let fence = try? await database.read({ db in try SavesTables.outbox.fence(in: db) }),
              let policies = try? await burrow.values(in: LatestRecords<String, SavePolicy>(SavePolicy.self))
        else { return }
        let changed = (try? await database.write { db -> [TitleID] in
            var changed: [TitleID] = []
            for (key, policy) in policies where key == policy.recordKey && policy.hasValidConsoleUser {
                guard try SavesTables.outbox.mayAdopt(SavePolicy.self, key: key, since: fence, in: db), try SavesTables.policy(of: policy.title, in: db) != policy else { continue }
                try SavesTables.store(policy, in: db)
                changed.append(policy.title)
            }
            return changed
        }) ?? []
        for title in changed { hub.send(.changed(title)) }
    }
}
