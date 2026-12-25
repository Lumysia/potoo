import Foundation
import GRDB
import PotooInterface

struct Effects: Sendable {
    var cancel: BuildRequestID?
    var collect = false
    var restore = false
    var rollback = false
}

extension GameInstaller {
    /// Decisions about one game never interleave, so a body must never wait for another turn of the
    /// same game.
    func turn<Value: Sendable>(_ title: TitleID, _ body: () async throws(Reason) -> Value) async throws(Reason) -> Value {
        try await turns.take(title, body)
    }

    func apply(_ effects: Effects, to title: TitleID) async {
        board.changed(title)
        sendIntents()
        reportHeld()
        if let request = effects.cancel {
            try? await client.cancel(request)
        }
        withdrawn[title] = nil
        ended.yield()
        if effects.restore {
            startRestore(title)
        }
        if effects.rollback {
            startRollback(title)
        }
        if effects.collect {
            await collect()
            await clearPendingCaches()
            await joinArchives()
        }
    }

    func stopWork(on title: TitleID) {
        withdraw(title)
        restores.removeValue(forKey: title)?.cancel()
        rollbacks.removeValue(forKey: title)?.cancel()
        board.clear(title)
    }

    private func withdraw(_ title: TitleID) {
        guard let preparing = preparations.removeValue(forKey: title) else { return }
        preparing.task.cancel()
        withdrawn[title] = preparing.request
    }

    func begin(_ title: TitleID) async -> Effects {
        withdraw(title)
        board.clear(title)
        let choice = await library.choice(for: title)
        do throws(Reason) {
            let replaced = try await transact { db -> PreparationRecord? in
                let previous = try InstallTables.preparation(title, db)
                try InstallTables.deletePreparation(title, db)
                try InstallTables.setCacheClear(title, false, db)
                var record = try InstallTables.recordOrEmpty(title, db)
                if record.rolledBack != nil {
                    record.rolledBack = nil
                    try InstallTables.save(record, db)
                }
                return previous
            }
            do throws(Reason) {
                guard let choice else { throw .noPlayChoice }
                var preparation = try await makePreparation(title, choice)
                preparation.inherited = replaced?.digests(for: device)
                let begun = preparation
                try await write { db in
                    try InstallTables.setCursor(choice, for: title, db)
                    try InstallTables.save(begun, db)
                }
                follow(begun)
            } catch {
                board.fail(title, error)
            }
            return Effects(cancel: replaced.flatMap { $0.isRunning ? $0.request.id : nil })
        } catch {
            board.fail(title, error)
            return Effects()
        }
    }

    func settle(_ title: TitleID) async {
        let effects = try? await turn(title) { () async throws(Reason) -> Effects in
            let key = self.ownIntentKey(title)
            let (intent, record, preparation, cursor) = try await self.transact { db in
                (
                    try InstallTables.intent(key, db),
                    try InstallTables.record(title, db),
                    try InstallTables.preparation(title, db),
                    try InstallTables.cursor(title, db)
                )
            }
            if intent?.wanted == false, record != nil || preparation != nil {
                let stopped = try await self.transact { db in try Self.forget(title, db) }
                return Effects(cancel: stopped)
            }
            let choice = await self.library.choice(for: title)
            let wanted = intent?.wanted == true
            var effects = Effects(restore: record.map { !self.isWhole($0) } ?? false, rollback: record?.pendingRollback != nil)
            if wanted, let choice, try await self.mustBegin(choice, cursor: cursor, record: record, preparation: preparation) {
                effects.cancel = await self.begin(title).cancel
            } else if let preparation, preparation.isRunning, wanted {
                self.follow(preparation)
            } else if let preparation, let failure = preparation.failure, failure.passes, wanted {
                if let resumed = try await self.clearFailure(of: preparation) {
                    self.log.note("title=\(title.rawValue) request=\(resumed.request.id.rawValue) phase=resuming after=\(failure.code)")
                    self.follow(resumed)
                }
            } else if wanted, record == nil, preparation == nil, choice != nil {
                effects.cancel = await self.begin(title).cancel
            }
            return effects
        }
        await apply(effects ?? Effects(), to: title)
    }

    private func clearFailure(of preparation: PreparationRecord) async throws(Reason) -> PreparationRecord? {
        try await transact { db in
            guard var stored = try InstallTables.preparation(preparation.title, db), stored.request.id == preparation.request.id else { return nil }
            stored.failure = nil
            try InstallTables.save(stored, db)
            return stored
        }
    }

    func recheck(_ title: TitleID) async {
        let effects = try? await turn(title) { () async throws(Reason) -> Effects in
            let key = self.ownIntentKey(title)
            let (intent, cursor, record, preparation) = try await self.transact { db in
                (try InstallTables.intent(key, db), try InstallTables.cursor(title, db), try InstallTables.record(title, db), try InstallTables.preparation(title, db))
            }
            guard intent?.wanted == true, let choice = await self.library.choice(for: title),
                  try await self.mustBegin(choice, cursor: cursor, record: record, preparation: preparation)
            else { return Effects() }
            return await self.begin(title)
        }
        await apply(effects ?? Effects(), to: title)
    }

    func catalogChanged(_ host: PersonRef) async {
        if let catalog = await client.catalog(of: host) {
            do throws(Reason) {
                try await library.update(from: catalog.games, on: host)
            } catch {
                log.problem("phase=library-update-failed reason=\(error.logged)")
            }
        }
        for title in await knownTitles() where await library.choice(for: title)?.host == host {
            await recheck(title)
        }
    }

    /// A build that runs goes on while its host still offers the engine version it is made with, and
    /// a game that is installed waits for the player when only the host moved on. Another engine
    /// than the player had chosen is taken up at once.
    private func mustBegin(_ choice: PlayChoice, cursor: PlayChoice?, record: InstallRecord?, preparation: PreparationRecord?) async throws(Reason) -> Bool {
        guard let cursor, buildInputs(of: choice) == buildInputs(of: cursor) else { return true }
        guard let catalog = await client.catalog(of: choice.host), let wanted = try? catalog.engine(for: choice, on: device, with: engines) else { return false }
        let running = preparation.flatMap { $0.isRunning ? $0.request.manifest.builtWith : nil }
        let isRepicked = choice.engine != cursor.engine
        if let made = running ?? record?.current?.artifact.builtWith ?? preparation?.request.manifest.builtWith, made != wanted {
            if isRepicked { return true }
            if running != nil { return !catalog.offers(made) }
            return record?.current == nil
        }
        if isRepicked { try await write { db in try InstallTables.setCursor(choice, for: choice.title, db) } }
        return false
    }

    private func buildInputs(of choice: PlayChoice) -> PlayChoice {
        var inputs = choice
        inputs.mods = codeMods(of: choice)
        inputs.versionNumber = nil
        inputs.engine = nil
        inputs.chosen = .distantPast
        return inputs
    }

    func knownTitles() async -> [TitleID] {
        let stored = try? await transact { db in
            (try InstallTables.intents(db), try InstallTables.records(db), try InstallTables.preparations(db))
        }
        guard let (intents, records, preparations) = stored else { return [] }
        let titles = intents.filter { $0.device == device.id }.map(\.title) + records.map(\.title) + preparations.map(\.title)
        return Set(titles).sorted()
    }

    nonisolated func ownIntentKey(_ title: TitleID) -> String {
        InstallIntent(device: device.id, title: title, wanted: true, at: .distantPast).recordKey
    }

    func digests(of build: InstallRecord.Build) -> [Digest] {
        build.chunks(for: device).map(\.digest)
    }

    /// The runtime clones the data chunks and unpacks the code chunk, so the folder counts as the
    /// code chunk once more.
    func layoutBytes(of artifact: ArtifactManifest) -> Int64 {
        artifact.uniqueChunks(for: device).filter { $0.role == .code }.reduce(0) { $0 + $1.size }
    }
}
