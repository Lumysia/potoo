import Foundation
import struct BurrowCore.AppData
import struct BurrowCore.LatestRecords
import GRDB
import PotooBurrow
import PotooInterface

extension SavesModule {
    public func policy(of title: TitleID) async -> SavePolicy {
        (await Self.log.attempt("read-policy") { try await reading(database) { db in try SavesTables.policy(of: title, in: db) } } ?? nil) ?? .standard(for: title)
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
        await records.send()
    }

    /// Starts syncing title policies through Burrow: hands over what waited and takes in the
    /// person's other devices' choices.
    public func connect(_ data: AppData, as device: String) async {
        records.connect(data)
        peer = device
        listener?.cancel()
        let changes = data.changes(in: LatestRecords<String, SavePolicy>(SavePolicy.self))
        listener = Task { [weak self] in
            for await _ in changes { await self?.absorbPolicies() }
        }
        await records.send()
        await absorbPolicies()
    }

    public func disconnect() {
        listener?.cancel()
        listener = nil
        records.disconnect()
    }

    private func absorbPolicies() async {
        await records.receive { data in
            try await data.values(in: LatestRecords<String, SavePolicy>(SavePolicy.self))
        } adopt: { policies, fence in
            let changed = try await database.write { db in
                var changed: [TitleID] = []
                for (key, policy) in policies where key == policy.recordKey && policy.hasValidConsoleUser {
                    guard try SavesTables.outbox.mayAdopt(SavePolicy.self, key: key, since: fence, in: db), try SavesTables.policy(of: policy.title, in: db) != policy else { continue }
                    try SavesTables.store(policy, in: db)
                    changed.append(policy.title)
                }
                return changed
            }
            for title in changed { hub.send(.changed(title)) }
        }
    }
}
