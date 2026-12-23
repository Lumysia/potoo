import Foundation
import GRDB
import PotooInterface

/// What a decision leaves to do once its turn is over: work that waits on the network or the
/// disk and must not hold up the next decision about the game.
struct Effects: Sendable {
    var cancel: BuildRequestID?
    var collect = false
    var restore = false
    var rollback = false
}

extension GameInstaller {
    /// Runs `body` once every earlier decision about `title` has finished, so decisions about one
    /// game never interleave. A body never waits for another turn of the same game.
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

    /// Stops the work under way for a game; called inside a turn that replaces or ends it.
    func stopWork(on title: TitleID) {
        preparations.removeValue(forKey: title)?.cancel()
        restores.removeValue(forKey: title)?.cancel()
        rollbacks.removeValue(forKey: title)?.cancel()
        board.clear(title)
    }

    /// Makes a new request from the library's current play choice, replacing any under way.
    /// Runs inside a turn.
    func begin(_ title: TitleID) async -> Effects {
        preparations.removeValue(forKey: title)?.cancel()
        board.clear(title)
        let choice = await library.choice(for: title)
        do throws(Reason) {
            let replaced = try await transact { db -> BuildRequestID? in
                let previous = try InstallTables.preparation(title, db)
                try InstallTables.deletePreparation(title, db)
                try InstallTables.setCacheClear(title, false, db)
                var record = try InstallTables.recordOrEmpty(title, db)
                if record.rolledBack != nil {
                    record.rolledBack = nil
                    try InstallTables.save(record, db)
                }
                return previous.flatMap { $0.isRunning ? $0.request.id : nil }
            }
            do throws(Reason) {
                guard let choice else { throw .noPlayChoice }
                let preparation = try await makePreparation(title, choice)
                try await write { db in
                    try InstallTables.setCursor(choice, for: title, db)
                    try InstallTables.save(preparation, db)
                }
                follow(preparation)
            } catch {
                board.fail(title, error)
            }
            return Effects(cancel: replaced)
        } catch {
            board.fail(title, error)
            return Effects()
        }
    }

    /// Brings one game in line with the latest play choice and the files at startup: a newer
    /// choice than the one last acted on starts a new request, a request for the current choice
    /// resumes (a failed one too when its reason passes by itself), a cancelled one or one failed
    /// for a lasting reason stays as it is, and a build with missing files is repaired.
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
            if wanted, let choice, await self.isBehind(choice, cursor: cursor, record: record, preparation: preparation) {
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

    /// The stored preparation with its failure dropped, while it is still the game's.
    private func clearFailure(of preparation: PreparationRecord) async throws(Reason) -> PreparationRecord? {
        try await transact { db in
            guard var stored = try InstallTables.preparation(preparation.title, db), stored.request.id == preparation.request.id else { return nil }
            stored.failure = nil
            try InstallTables.save(stored, db)
            return stored
        }
    }

    /// Starts a new request when the game's play choice or its host's catalog moved past what
    /// this device last asked for.
    func recheck(_ title: TitleID) async {
        let effects = try? await turn(title) { () async throws(Reason) -> Effects in
            let key = self.ownIntentKey(title)
            let (intent, cursor, record, preparation) = try await self.transact { db in
                (try InstallTables.intent(key, db), try InstallTables.cursor(title, db), try InstallTables.record(title, db), try InstallTables.preparation(title, db))
            }
            guard intent?.wanted == true, let choice = await self.library.choice(for: title),
                  await self.isBehind(choice, cursor: cursor, record: record, preparation: preparation)
            else { return Effects() }
            return await self.begin(title)
        }
        await apply(effects ?? Effects(), to: title)
    }

    func catalogChanged(_ host: PersonID) async {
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

    /// Whether a new request has to start by itself: the player's choice is newer than the
    /// cursor, or the host's catalog now builds with another engine commit than a preparation
    /// under way or than a request that installed nothing yet. A host that moved on from an
    /// installed, playable build starts nothing: that is an update the player asks for
    /// (`InstallState.update`).
    private func isBehind(_ choice: PlayChoice, cursor: PlayChoice?, record: InstallRecord?, preparation: PreparationRecord?) async -> Bool {
        guard let cursor, buildInputs(of: choice) == buildInputs(of: cursor) else { return true }
        guard record?.current == nil || preparation?.isRunning == true else { return false }
        guard let made = preparation?.request.manifest.engineCommit ?? record?.current?.artifact.engineCommit,
              let catalog = await client.catalog(of: choice.host)
        else { return false }
        return catalog.engineCommit != made
    }

    /// What of a play choice a build is made from. A choice that differs only in mods laid over
    /// the game at launch needs no new build.
    private func buildInputs(of choice: PlayChoice) -> PlayChoice {
        var inputs = choice
        inputs.mods = codeMods(of: choice)
        inputs.versionNumber = nil
        inputs.chosen = .distantPast
        return inputs
    }

    /// Every game this device has, prepares or is asked to have.
    func knownTitles() async -> [TitleID] {
        let stored = try? await transact { db in
            (try InstallTables.intents(db), try InstallTables.records(db), try InstallTables.preparations(db))
        }
        guard let (intents, records, preparations) = stored else { return [] }
        let titles = intents.filter { $0.device == device.id }.map(\.title) + records.map(\.title) + preparations.map(\.title)
        return Set(titles).sorted()
    }

    /// The record key of this device's intent for a game.
    nonisolated func ownIntentKey(_ title: TitleID) -> String {
        InstallIntent(device: device.id, title: title, wanted: true, at: .distantPast).recordKey
    }

    func digests(of build: InstallRecord.Build) -> [Digest] {
        build.chunks(for: device).map(\.digest)
    }

    /// What a build's laid-out folder takes beyond its chunks: the runtime clones the data chunks
    /// (no extra space on APFS, and a clone's size can't be told from a copy's) and unpacks the
    /// code chunk, so the folder is counted as the code chunk once more.
    func layoutBytes(of artifact: ArtifactManifest) -> Int64 {
        artifact.uniqueChunks(for: device).filter { $0.role == .code }.reduce(0) { $0 + $1.size }
    }
}
