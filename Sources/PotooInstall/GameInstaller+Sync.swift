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

    /// Withdrawing this device's intent removes the game in the same transaction, so the two never
    /// part.
    private func adopt(_ intent: InstallIntent, since fence: RecordOutbox.Fence) async {
        let title = intent.title
        let mine = intent.device == device.id
        let effects = try? await turn(title) { () async throws(Reason) -> Effects in
            let (adopted, stopped, present) = try await self.transact { db -> (Bool, BuildRequestID?, Bool) in
                guard try InstallTables.outbox.mayAdopt(InstallIntent.self, key: intent.recordKey, since: fence, in: db),
                      try InstallTables.intent(intent.recordKey, db) != intent
                else { return (false, nil, false) }
                try InstallTables.storeIntent(intent, db)
                guard mine else { return (true, nil, false) }
                if !intent.wanted {
                    return (true, try Self.forget(title, db), false)
                }
                return (true, nil, try InstallTables.record(title, db) != nil || InstallTables.preparation(title, db) != nil)
            }
            guard adopted, mine else { return Effects() }
            if !intent.wanted {
                self.stopWork(on: title)
                return Effects(cancel: stopped, collect: true)
            }
            return present ? Effects() : await self.begin(title)
        }
        await apply(effects ?? Effects(), to: title)
        if mine, !intent.wanted, effects?.collect == true { await dropCache(of: title) }
    }
}
