import Foundation
import GRDB
import PotooInterface

extension SavesModule: SaveSync {
    public func state() async -> SaveSyncState {
        guard let places else { return SaveSyncState(choice: nil, offersICloud: false) }
        let offersICloud = places.iCloud != nil
        func state(_ choice: SaveSyncChoice?, _ trouble: Reason? = nil) -> SaveSyncState { SaveSyncState(choice: choice, trouble: trouble, offersICloud: offersICloud) }
        switch current.place {
        case .thisDevice: return state(.thisDevice)
        case .folder(let folder):
            guard let cloud else { return state(.folder(folder.name), .unsupported) }
            return state(.folder(folder.name), await cloud.status().trouble)
        case .iCloud: return state(.iCloud, await iCloudTrouble(places))
        case nil:
            let isUsed = await Self.log.attempt("read-used-icloud") { [person] in try await reading(store) { db in try person.map { try SavesTables.isInICloud($0, in: db) } } } ?? false
            return offersICloud || isUsed == true ? state(.iCloud, await iCloudTrouble(places)) : state(nil)
        }
    }

    private func iCloudTrouble(_ places: SavePlaces) async -> Reason? {
        guard let iCloud = places.iCloud else { return .saveICloudMissing }
        return await iCloud.status().trouble
    }

    public func choose(_ target: SaveSyncTarget) async throws(Reason) {
        guard let places else { throw .noOnlineIdentity }
        guard !isChoosing else { throw .busy }
        isChoosing = true
        defer { isChoosing = false }
        let place = try await place(for: target, places), old = cloud
        let next = places.open(place, renewed: Self.renewing(in: database))
        if let next {
            if let trouble = await next.status().trouble { throw trouble }
            if let old, !(current.isICloud && place == .iCloud), await old.status().trouble == nil { try await bring(from: old, to: next) }
        } else if let old {
            await Self.log.attempt("remember-history") { try await rememberHistory(in: old) }
        }
        try await writing(database) { db in try SavesTables.setPlace(place, in: db) }
        current.set(place, next)
        beyondMending = []
        Self.log.note("saves sync with \(target.logged)")
        await tellAll(besides: next)
        await sendWaiting()
    }

    private func place(for target: SaveSyncTarget, _ places: SavePlaces) async throws(Reason) -> ChosenPlace {
        switch target {
        case .thisDevice: return .thisDevice
        case .iCloud:
            guard places.iCloud != nil else { throw .saveICloudMissing }
            return .iCloud
        case .folder(let picked):
            guard let folders = places.folders else { throw .unsupported }
            return .folder(try await folders.keep(picked))
        }
    }

    static func renewing(in database: any DatabaseWriter) -> @Sendable (KeptFolder) async -> Void {
        { folder in
            await log.attempt("renew-folder") {
                try await database.write { db in
                    guard case .folder(let kept) = try SavesTables.place(in: db), kept.id == folder.id else { return }
                    try SavesTables.setPlace(.folder(folder), in: db)
                }
            }
        }
    }

    private func tellAll(besides next: (any SaveCloud)?) async {
        var titles = await Self.log.attempt("read-parts") { try await reading(store) { [rows] db in Set(try rows.parts(in: db).map(\.0)) } } ?? []
        if let next, let there = await Self.log.attempt("read-titles", { try await next.titles() }) { titles.formUnion(there) }
        for title in titles { hub.send(.changed(title)) }
    }

    private func bring(from old: any SaveCloud, to new: any SaveCloud) async throws(Reason) {
        let known = try await reading(store) { [rows] db in Set(try rows.parts(in: db).map(\.0)) }
        for title in try await old.titles().union(known).sorted(by: { $0.rawValue < $1.rawValue }) {
            let started = ContinuousClock.now
            try await bring(title, from: old, to: new)
            Self.log.note("brought title=\(title.rawValue) took=\((ContinuousClock.now - started).milliseconds)ms")
        }
    }

    /// Each history is read after its save: an entry goes ahead of the save it is about.
    private func bring(_ title: TitleID, from old: any SaveCloud, to new: any SaveCloud) async throws(Reason) {
        let game: GameEngine
        do throws(Reason) {
            game = try await engine(title)
        } catch where error.code == Reason.unknownEngine.code {
            Self.log.problem("bring title=\(title.rawValue) left reason=\(error.logged)")
            return
        }
        let from = try await place(of: title, in: old)
        try await old.download(title, at: from)
        do throws(Reason) {
            _ = try await ready(title)
            try await claimDeviceSave(title, game, old, into: from)
            try await separateCloud(title, game, old, into: from)
        } catch where error == Self.unknownOwner || error.code == Reason.damagedFile.code {
            Self.log.problem("bring title=\(title.rawValue) older=left reason=\(error.logged)")
        }
        for part in [SavePart.player(slot), .device] {
            guard let owner = from.owner(of: part) else { continue }
            let report: SaveReport
            do throws(Reason) {
                report = try await game.runtime.saveReport(of: title, part: part, cloud: from)
            } catch where error.code == Reason.damagedFile.code {
                Self.log.problem("bring title=\(title.rawValue) part=\(part.rawValue) reason=\(error.logged)")
                continue
            }
            guard let save = report.cloud else {
                if report.isCloudDamaged { Self.log.problem("bring title=\(title.rawValue) part=\(part.rawValue) reason=damaged-there") }
                continue
            }
            let history = try await old.lineage(of: title, owner: owner, as: part)
            try await bring(Brought(title: title, part: part, owner: owner, save: save, history: history), game, from: from, to: new)
        }
    }

    fileprivate struct Brought {
        var title: TitleID
        var part: SavePart
        var owner: SaveOwner
        var save: SaveVersion
        var history: SaveLineage
    }

    private func bring(_ brought: Brought, _ game: GameEngine, from: SaveCloudPlace, to new: any SaveCloud) async throws(Reason) {
        let title = brought.title, part = brought.part, save = brought.save
        let into = try await place(of: title, in: new)
        try await new.download(title, at: into)
        let there = try await new.lineage(of: title, owner: brought.owner, as: part)
        try await carryHistory(brought, missingIn: there, to: new)
        let report = try await game.runtime.saveReport(of: title, part: part, cloud: into)
        switch brought.compared(with: report, there) {
        case .older:
            guard try await game.runtime.bringSave(save.digest, of: title, part: part, from: from, to: into, over: report.cloud?.digest) else { throw .cloudChanged }
            guard try await game.runtime.saveReport(of: title, part: part, cloud: into).cloud?.digest == save.digest else { throw .cloudUnavailable.with(["step": "write"]) }
        case .sameOrNewer: break
        case .apart: try await keepHere(brought, game, from: from)
        }
    }

    /// The history goes first, so another device that sees the save there already knows it. It stays in this device's own too, which writes its file again when that is lost.
    private func carryHistory(_ brought: Brought, missingIn there: SaveLineage, to new: any SaveCloud) async throws(Reason) {
        let known = Set(there.entries.map(\.id)), entries = brought.history.entries, part = brought.part, person = brought.owner.whose
        try await new.append(entries.filter { !known.contains($0.id) }, of: brought.title, owner: brought.owner, by: device)
        try await remember(entries, of: part, for: person)
    }

    private func remember(_ entries: [SaveLineageEntry], of part: SavePart, for person: PersonRef) async throws(Reason) {
        try await writing(store) { [rows] db in
            for entry in entries {
                try rows.record(entry, kept: true, in: db)
                try rows.setAppended(entry.id, of: part, for: person, in: db)
            }
        }
    }

    /// Without what other devices added to it, this device's saves from before and after theirs would look like two lines of play the next time saves sync.
    private func rememberHistory(in old: any SaveCloud) async throws(Reason) {
        for (title, part) in try await reading(store, { [rows] db in try rows.parts(in: db) }) {
            guard let owner = try await owner(of: part) else { continue }
            try await remember(try await old.lineage(of: title, owner: owner, as: part).entries, of: part, for: owner.whose)
        }
    }

    /// The new place has progress of its own, which stays. The old place's is taken onto this device, so its next launch asks between the two, or kept as a backup when this device has other progress itself.
    private func keepHere(_ brought: Brought, _ game: GameEngine, from: SaveCloudPlace) async throws(Reason) {
        let title = brought.title, part = brought.part, save = brought.save
        _ = await bringUp(title, part, game.runtime, in: from)
        let history = try await knownLineage(of: title, part: part)
        let here = try await game.runtime.saveReport(of: title, part: part, cloud: nil).local.flatMap { history.version(of: $0.digest) }
        let known = history.version(of: save.digest)
        if let here, let known, history.isAncestor(known, of: here) { return }
        try await keep(.replaced, of: title, part: part, digest: save.digest, gameBuild: known?.gameBuild, entry: known?.id) { target throws(Reason) in
            try await game.runtime.exportCloudSave(of: title, part: part, cloud: from, expecting: save.digest, to: target)
        }
        await trim(title, part)
    }
}

private enum Compared {
    case older
    case sameOrNewer
    case apart
}

private extension SavesModule.Brought {
    /// What the new place has beside this save. A save can come later than its history there, so versions only that history knows count as much as the save itself.
    func compared(with report: SaveReport, _ there: SaveLineage) -> Compared {
        guard !report.isCloudDamaged else { return .apart }
        if report.cloud?.digest == save.digest { return .sameOrNewer }
        let known = Set(history.entries.map(\.id)), others = there.entries.filter { !known.contains($0.id) }
        let combined = SaveLineage(history.entries + others)
        let mine = combined.version(of: save.digest)
        func isOlder(_ entry: SaveLineageEntry) -> Bool { mine.map { combined.isAncestor(entry, of: $0) } ?? false }
        if let held = report.cloud?.digest {
            guard let mine, let held = combined.version(of: held) else { return .apart }
            if isOlder(held), others.allSatisfy(isOlder) { return .older }
            return combined.isAncestor(mine, of: held) ? .sameOrNewer : .apart
        }
        return others.allSatisfy(isOlder) ? .older : .apart
    }
}

private extension SaveSyncTarget {
    var logged: String {
        switch self {
        case .iCloud: "icloud"
        case .folder: "folder"
        case .thisDevice: "this-device"
        }
    }
}
