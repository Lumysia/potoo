import struct BurrowCore.AppData
import Foundation
import GRDB
import PotooBurrow
import PotooInterface

extension GameInstaller {
    /// Syncs install intents through Burrow from now on: hands over what waited, and follows
    /// intents other devices write for this one (install remotely, or withdraw).
    public func connect(_ data: AppData) {
        let sync = IntentSync(database: database, burrow: data)
        intents = sync
        let changes = sync.changes()
        listeners.append(Task { [weak self] in
            for await _ in changes {
                await sync.receive { intent, fence in await self?.adopt(intent, since: fence) }
            }
        })
        sendIntents()
    }

    func sendIntents() {
        guard let intents else { return }
        Task { await intents.send() }
    }

    func reportHeld() {
        Task { await held.report() }
    }

    /// Takes an intent from Burrow in the game's turn, if no local write is newer. Withdrawing
    /// this device's intent removes the game in the same transaction, so the two never part, and
    /// then its files and caches, as deleting it here does.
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
