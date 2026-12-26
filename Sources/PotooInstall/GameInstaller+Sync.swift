import BurrowCore
import Foundation
import GRDB
import PotooBurrow
import PotooInterface

extension GameInstaller {
    private static var intentRecords: LatestRecords<String, InstallIntent> { LatestRecords(InstallIntent.self) }

    public func connect(_ data: AppData) {
        intents.connect(data)
        let changes = data.changes(in: Self.intentRecords)
        following?.cancel()
        following = Task { [weak self] in
            for await _ in changes { await self?.receiveIntents() }
        }
        sendIntents()
    }

    public func disconnect() {
        following?.cancel()
        following = nil
        intents.disconnect()
    }

    func sendIntents() {
        Task { await intents.send() }
    }

    private func receiveIntents() async {
        await intents.receive { data in
            try await data.values(in: Self.intentRecords)
        } adopt: { values, fence in
            for (key, intent) in values.sorted(by: { $0.key < $1.key }) where key == intent.recordKey {
                await adopt(intent, since: fence)
            }
        }
    }

    func reportHeld() {
        Task { await held.report() }
    }

    private enum Adoption {
        case kept
        case told
        case taken(stopped: BuildRequestID?, present: Bool)
    }

    private func adopt(_ intent: InstallIntent, since fence: RecordOutbox.Fence) async {
        let title = intent.title
        let mine = intent.device == device.id
        let effects = try? await turn(title) { () async throws(Reason) -> Effects? in
            let adoption = try await self.transact { db -> Adoption in
                guard try InstallTables.outbox.mayAdopt(InstallIntent.self, key: intent.recordKey, since: fence, in: db) else { return .kept }
                let stored = try InstallTables.intent(intent.recordKey, db)
                if let stored, stored.at >= intent.at {
                    guard mine, stored != intent else { return .kept }
                    try InstallTables.outbox.write(stored, in: db)
                    return .told
                }
                try InstallTables.storeIntent(intent, db)
                guard mine else { return .kept }
                if !intent.wanted {
                    return .taken(stopped: try Self.forget(title, db), present: false)
                }
                return .taken(stopped: nil, present: try InstallTables.record(title, db) != nil || InstallTables.preparation(title, db) != nil)
            }
            switch adoption {
            case .kept:
                return nil
            case .told:
                self.sendIntents()
                return nil
            case .taken(let stopped, _) where !intent.wanted:
                self.stopWork(on: title)
                return Effects(cancel: stopped, collect: true)
            case .taken(_, let present):
                guard !present, await self.library.choice(for: title) != nil else { return nil }
                return await self.begin(title)
            }
        }
        guard let effects = effects ?? nil else { return }
        await apply(effects, to: title)
        if mine, !intent.wanted, effects.collect { await dropCache(of: title) }
    }
}
