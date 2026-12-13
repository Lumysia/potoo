import struct BurrowCore.AppData
import struct BurrowCore.LatestRecords
import Foundation
import GRDB
import PotooBurrow
import PotooInterface

extension GameInstaller {
    /// Syncs install intents through Burrow from now on: hands over what waited, and follows
    /// intents other devices write for this one (install remotely, or withdraw). Burrow's change
    /// stream only says that something changed; the intents are read afresh behind a fence.
    public func connect(_ data: AppData) {
        burrow = data
        let intents = data.changes(in: LatestRecords<String, InstallIntent>(InstallIntent.self))
        listeners.append(Task { [weak self] in
            for await _ in intents { await self?.absorbIntents() }
        })
        pumpRecords()
    }

    private func absorbIntents() async {
        guard !absorbing else {
            absorbAgain = true
            return
        }
        absorbing = true
        repeat {
            absorbAgain = false
            await absorbOnce()
        } while absorbAgain
        absorbing = false
    }

    private func absorbOnce() async {
        guard let burrow,
              let fence = try? await transact({ db in try InstallTables.outbox.fence(in: db) }),
              let intents = try? await burrow.values(in: LatestRecords<String, InstallIntent>(InstallIntent.self))
        else { return }
        for (key, intent) in intents.sorted(by: { $0.key < $1.key }) where key == intent.recordKey {
            await adopt(intent, since: fence)
        }
    }

    /// Takes an intent from Burrow in the game's turn, if no local write is newer. Withdrawing
    /// this device's intent removes the game in the same transaction, so the two never part.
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
                return Effects(cancel: stopped)
            }
            return present ? Effects() : await self.begin(title)
        }
        await apply(effects ?? Effects(), to: title)
    }

    /// Tells each host whose builds changed here which of its chunks this device keeps. Sends
    /// one at a time, and clears a host's change only if no newer one came while it was sent.
    func pumpHeld() {
        Task { await self.reportHeld() }
    }

    private func reportHeld() async {
        guard !reporting else {
            reportAgain = true
            return
        }
        reporting = true
        repeat {
            reportAgain = false
            guard let (changed, records) = try? await transact({ db in (try InstallTables.heldChanged(db), try InstallTables.records(db)) }) else { break }
            for (host, revision) in changed {
                let chunks = Set(records.flatMap { $0.builds.filter { $0.host == host }.flatMap { digests(of: $0) } }).filter { folder.has($0) }
                do {
                    try await client.reportHeld(HeldChunks(device: device.id, chunks: chunks.sorted()), to: host)
                    try await write { db in try InstallTables.clearHeldChanged(host, revision: revision, db) }
                } catch {
                    continue
                }
            }
        } while reportAgain
        reporting = false
    }

    func pumpRecords() {
        guard let burrow else { return }
        guard !pumping else {
            pumpAgain = true
            return
        }
        pumping = true
        Task {
            repeat {
                pumpAgain = false
                try? await InstallTables.outbox.pump(database, to: burrow)
            } while pumpAgain
            pumping = false
        }
    }
}
