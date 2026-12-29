import Foundation
import GRDB
import PotooInterface

extension SavesModule {
    public func check(_ title: TitleID, part: SavePart, expected: Digest?) async throws(Reason) -> SaveCheck {
        try await compare(title, part, expected: expected).check
    }

    public func standing(of title: TitleID, part: SavePart, expected: Digest?) async throws(Reason) -> SaveStanding {
        let compared = try await compare(title, part, expected: expected)
        return SaveStanding(cloud: compared.cloud, folder: compared.folder, local: compared.report?.local, cloudCopy: compared.folder == nil ? nil : compared.report?.cloud, check: compared.check, leftOpen: compared.leftOpen, isUnknownSaveLeftOpen: compared.isUnknownSaveLeftOpen)
    }

    private struct StepTimes {
        private(set) var line = ""
        private var last = ContinuousClock.now

        mutating func ended(_ step: String) {
            let now = ContinuousClock.now
            line += (line.isEmpty ? "" : " ") + "\(step)=\((now - last).milliseconds)ms"
            last = now
        }
    }

    private struct Comparison {
        var cloud: SaveCloudStatus?
        var folder: URL?
        var report: SaveReport?
        var check: SaveCheck
        var leftOpen: [SaveLineageEntry] = []
        var isUnknownSaveLeftOpen = false
    }

    private func unavailable(_ reason: Reason, _ status: SaveCloudStatus, _ title: TitleID, _ part: SavePart, _ game: GameEngine) async -> Comparison {
        let report = await readLocal(title, part, game)
        return Comparison(cloud: status, report: report, check: .ask(.cloudUnavailable(reason, local: report?.local)))
    }

    private func readLocal(_ title: TitleID, _ part: SavePart, _ game: GameEngine) async -> SaveReport? {
        await Self.log.attempt("read-local title=\(title.rawValue)") { try await game.runtime.saveReport(of: title, part: part, cloud: nil) }
    }

    private func compare(_ title: TitleID, _ part: SavePart, expected: Digest?) async throws(Reason) -> Comparison {
        var steps = StepTimes()
        defer { Self.log.note("compare title=\(title.rawValue) part=\(part.rawValue) \(steps.line)") }
        let game = try await ready(title, for: part)
        steps.ended("ready")
        guard let cloud, try await owner(of: part) != nil else {
            if part == .device { try await takeEarlyImport(of: title, game, from: nil) }
            return Comparison(report: await readLocal(title, part, game), check: .ready(SaveDecision(choice: .offline)))
        }
        let status = await cloud.status()
        switch status {
        case .available: break
        case .signedOut, .unavailable:
            if part == .device { try await takeEarlyImport(of: title, game, from: nil) }
        }
        switch status {
        case .available: break
        case .signedOut: return await unavailable(.cloudUnavailable, status, title, part, game)
        case .unavailable(let reason): return await unavailable(reason, status, title, part, game)
        }
        let place: SaveCloudPlace
        do throws(Reason) {
            place = try await self.place(of: title, in: cloud)
            steps.ended("place")
            try await cloud.download(title, at: place)
            steps.ended("download")
            try await claimDeviceSave(title, game, cloud, into: place)
            steps.ended("claim")
            try await separateCloud(title, game, cloud, into: place)
            steps.ended("separate")
            if part == .device {
                try await takeEarlyImport(of: title, game, from: place)
                try await bringAlong(title, game, from: place)
                steps.ended("along")
            }
        } catch {
            steps.ended("failed")
            Self.log.problem("step=compare title=\(title.rawValue) part=\(part.rawValue) reason=\(error.logged)")
            return await unavailable(error, status, title, part, game)
        }
        await appendWaiting()
        steps.ended("append")
        let report = try await game.runtime.saveReport(of: title, part: part, cloud: place)
        steps.ended("report")
        let alwaysAsk = await settings?.value(of: Self.alwaysAsk, for: nil)?.value == .bool(true)
        let history: SaveLineage
        do throws(Reason) {
            history = try await lineage(of: title, part: part, isConnected: true)
        } catch {
            return Comparison(cloud: status, folder: place.saves[part]?.game, report: report, check: .ask(.cloudUnavailable(error, local: report.local)))
        }
        steps.ended("history")
        if part == .device {
            let digests = Set(history.entries.map(\.digest))
            await Self.log.attempt("take-set-aside title=\(title.rawValue)") { try await writing(store) { [rows] db in try rows.takeSetAside(of: title, in: digests, in: db) } }
        }
        let leftOpen = try await reading(store) { [rows] db in try rows.leftOpen(of: title, part: part, in: db) }
        let check = SaveCheck.comparing(report, in: history, leftOpen: leftOpen, expected: expected, alwaysAsk: alwaysAsk)
        return Comparison(cloud: status, folder: place.saves[part]?.game, report: report, check: check, leftOpen: history.waiting(among: leftOpen, beside: report), isUnknownSaveLeftOpen: history.isUnknownSaveWaiting(among: leftOpen, beside: report))
    }

    private struct Start {
        var part: SavePart
        var decision: SaveDecision
        var report: SaveReport
        var history: SaveLineage
    }

    public func plan(_ title: TitleID, playing slot: UserSlot, decisions: [SavePart: SaveDecision]) async throws(Reason) -> SavePlan {
        let game = try await ready(title)
        let keepsDevice = try await kinds(of: title, game).contains(.device)
        if keepsDevice { try await hold(title, for: rows, game) }
        let offline = decisions[.player(slot)]?.choice == .offline || decisions.values.allSatisfy { $0.choice == .offline }
        var place: SaveCloudPlace?
        if !offline, let cloud { place = try await self.place(of: title, in: cloud) }
        var starts: [Start] = []
        for (part, decision) in decisions.sorted(by: { $0.key < $1.key }) {
            let syncing = place != nil && decision.choice != .offline
            let report = try await game.runtime.saveReport(of: title, part: part, cloud: syncing ? place : nil)
            if syncing, !decision.holds(for: report) { throw .cloudChanged }
            if syncing, decision.choice == .cloud, let here = report.local?.digest, let taken = report.cloud?.digest, taken != here,
               await game.runtime.holdsSave(of: title, slot: slot) { throw .saveHeldByMod }
            let history = syncing ? try await lineage(of: title, part: part, isConnected: true) : try await knownLineage(of: title, part: part)
            starts.append(Start(part: part, decision: decision, report: report, history: history))
        }
        for start in starts { try await begin(start, of: title, game.runtime, in: place) }
        var synced = place
        for other in place?.people.keys.sorted() ?? [] where other != slot {
            if let place, await !bringUp(title, .player(other), game.runtime, in: place) { synced?.saves[.player(other)] = nil }
        }
        await noteWhatIsHere(title, except: Set(decisions.keys), game.runtime)
        if keepsDevice {
            let player = self.slot
            try await writing(store) { [rows] db in try SavesTables.setPlayed(title, by: rows.holder, in: player, in: db) }
        }
        guard let synced else { return .localOnly }
        let sent = Set(decisions.keys).union(synced.people.keys.map(SavePart.player))
        let (entries, waiting) = try await reading(store) { [rows] db in
            let entries = try Dictionary(uniqueKeysWithValues: sent.compactMap { part in try rows.currentEntry(of: title, part: part, in: db).map { (part, $0) } })
            return (entries, try rows.unappended(for: synced.people, in: db).filter { $0.title == title && sent.contains($0.part) })
        }
        return SavePlan(starts: decisions.mapValues { SaveStart(choice: $0.choice, against: $0.against, cloudDamage: $0.cloudDamage) }, cloud: synced, history: SaveHistoryStart(device: device, peer: peer, entries: entries, waiting: waiting))
    }

    public func keepBeforeMod(_ mod: WorkshopEntryID, of title: TitleID, part: SavePart, build: InstalledBuild) async throws(Reason) {
        let game = try await ready(title, for: part)
        let kind = "mod:\(mod.rawValue):\(build.request.rawValue)"
        let holder = rows.holder(of: part)
        let kept = try await reading(store) { db in
            try Bool.fetchOne(db, sql: "SELECT 1 FROM \(SavesTables.snapshot) WHERE title = ? AND slot = ? AND holder = ? AND kind = ?", arguments: [title.rawValue, part.rawValue, holder, kind]) ?? false
        }
        guard !kept, let digest = try await game.runtime.saveReport(of: title, part: part, cloud: nil).local?.digest else { return }
        let relative = Self.backupFolder(of: title, part: part, kind: "mod")
        let target = storage.folder(.snapshots).appendingPathComponent(relative, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        } catch {
            throw Reason(error)
        }
        do throws(Reason) {
            try await game.runtime.exportLocalSave(of: title, part: part, to: target)
            try await writing(store) { [rows] db in
                try rows.addSnapshot(of: title, part: part, kind: kind, number: 0, gameBuild: build.artifact.gameBuild.rawValue, digest: digest, taken: Date(), entry: nil, folder: relative, in: db)
            }
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw error
        }
        await trim(title, part)
        hub.send(.changed(title))
    }

    private func begin(_ start: Start, of title: TitleID, _ runtime: any EngineRuntime, in place: SaveCloudPlace?) async throws(Reason) {
        let part = start.part, history = start.history, report = start.report
        if let place, start.decision.choice == .local, let replaced = report.cloud, replaced.digest != report.local?.digest {
            let known = history.version(of: replaced.digest)
            try await keep(.replaced, of: title, part: part, digest: replaced.digest, gameBuild: known?.gameBuild, entry: known?.id) { target throws(Reason) in
                try await runtime.exportCloudSave(of: title, part: part, cloud: place, expecting: replaced.digest, to: target)
            }
        }
        if start.decision.choice == .cloud, let replaced = report.local, replaced.digest != report.cloud?.digest {
            let known = history.version(of: replaced.digest)
            try await keep(.replaced, of: title, part: part, digest: replaced.digest, gameBuild: known?.gameBuild, entry: known?.id) { target throws(Reason) in
                try await runtime.exportLocalSave(of: title, part: part, to: target)
            }
        }
        if let place, start.decision.choice == .cloud, let taken = report.cloud?.digest, taken != report.local?.digest {
            let folder = storage.folder(.temporary).appendingPathComponent("cloud-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            try await runtime.exportCloudSave(of: title, part: part, cloud: place, expecting: taken, to: folder)
            _ = try await runtime.restoreSave(of: title, part: part, from: folder)
        }
        let chosen = start.decision.choice == .cloud ? report.cloud?.digest : report.local?.digest
        await trim(title, part)
        try await record(start.decision, chosen: chosen, of: title, part: part, history: history)
    }

    private func bringUp(_ title: TitleID, _ part: SavePart, _ runtime: any EngineRuntime, in place: SaveCloudPlace) async -> Bool {
        do throws(Reason) {
            let compared = try await compare(title, part, expected: nil)
            guard case .ready(let decision) = compared.check, decision.choice != .offline, let report = compared.report else { return false }
            try await begin(Start(part: part, decision: decision, report: report, history: try await lineage(of: title, part: part, isConnected: true)), of: title, runtime, in: place)
            return true
        } catch {
            Self.log.problem("other player title=\(title.rawValue) reason=\(error.code)")
            return false
        }
    }

    private func noteWhatIsHere(_ title: TitleID, except decided: Set<SavePart>, _ runtime: any EngineRuntime) async {
        await Self.log.attempt("note-saves title=\(title.rawValue)") {
            let known = try await reading(store) { [rows] db in try rows.parts(in: db).filter { $0.0 == title }.map(\.1) }
            for part in known where !decided.contains(part) {
                guard let local = try await runtime.saveReport(of: title, part: part, cloud: nil).local?.digest else { continue }
                let current = try await reading(store) { [rows] db in try rows.currentEntry(of: title, part: part, in: db) }
                let history = try await knownLineage(of: title, part: part)
                guard history.entries.first(where: { $0.id == current })?.digest != local, let here = history.version(of: local) else { continue }
                try await writing(store) { [rows] db in try rows.setCurrent(here, in: db) }
            }
        }
    }

    private func record(_ decision: SaveDecision, chosen: Digest?, of title: TitleID, part: SavePart, history: SaveLineage) async throws(Reason) {
        try await writing(store) { [rows, device, peer] db in
            let current = try rows.currentEntry(of: title, part: part, in: db)
            try rows.leaveOpen(decision.leavesOpen, of: title, part: part, in: db)
            guard let chosen else { return try rows.clearCurrent(of: title, part: part, in: db) }
            let start = history.start(taking: chosen, by: decision, current: current, of: title, part: part, device: device, peer: peer)
            if start.isNew { try rows.insert(start.entry, in: db) } else { try rows.setCurrent(start.entry, in: db) }
        }
        await appendWaiting()
    }
}
