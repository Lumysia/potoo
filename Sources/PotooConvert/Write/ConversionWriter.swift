import Foundation
import PotooInterface

public struct ConversionTarget: Sendable {
    public var person: String
    public var oldDevice: String
    public var newDevices: [String: DeviceID]
    public var slot: UserSlot

    /// One new install taking over an old device: `oldDevice` is the device whose console id it
    /// keeps, `newDevices` names the new install of each of the person's old devices, so play
    /// history keeps the device it was played on, and `slot` is the player's user slot there.
    public init(person: String, oldDevice: String, newDevices: [String: DeviceID], slot: UserSlot) {
        self.person = person
        self.oldDevice = oldDevice
        self.newDevices = newDevices
        self.slot = slot
    }
}

public struct ConversionReport: Hashable, Sendable {
    public var identity: String?
    public var saves: [TitleID: SaveVersion] = [:]
    public var kept: [TitleID: [Digest]] = [:]
    public var consoleUsers: [TitleID: String] = [:]
    public var settings: [String] = []
    public var playRecords = 0
    public var skipped: [String] = []
}

public struct ConversionWriter: Sendable {
    let snapshot: Snapshot
    let plan: ConversionPlan

    public init(snapshotAt root: URL, plan: ConversionPlan) throws {
        snapshot = try Snapshot.open(root)
        self.plan = plan
    }

    /// Stages every person's chosen save the way `write` does and checks it hashes to the planned
    /// save, writing nothing anywhere else. One line per save.
    public func checkSaves(scratch: URL) -> [String] {
        plan.people.flatMap { person in
            person.saves.flatMap { save -> [String] in
                guard let chosen = save.chosen else { return [] }
                let older = save.alternatives.map(\.copy).filter { $0.origin == .device }
                return [check(chosen, "\(person.person) \(save.title) (\(chosen.origin.rawValue))", scratch: scratch)]
                    + older.map { check($0, "\(person.person) \(save.title) older copy from \($0.source)", scratch: scratch) }
            }
        }
    }

    private func check(_ copy: SaveCopy, _ label: String, scratch: URL) -> String {
        let folder = scratch.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            try SaveStaging.stage(copy, from: snapshot, into: folder)
            return "ok \(label)"
        } catch {
            return "FAILED \(label): \(error)"
        }
    }

    public func write(_ target: ConversionTarget, runtime: any EngineRuntime, saves: any Saves, play: any PlaySessions, settings: any SettingsStore, engineSetting: EngineSetting, gameBuild: (TitleID) -> GameBuildID?, scratch: URL) async throws -> ConversionReport {
        guard let person = plan.people.first(where: { $0.person == target.person }) else { throw ConvertError.badManifest("no person \(target.person) in the plan") }
        var report = ConversionReport()
        if let high = person.consoleUsers.devices.first(where: { $0.device == target.oldDevice && $0.found })?.high {
            try await runtime.adoptDeviceIdentity(high)
            report.identity = high
        } else {
            report.skipped.append("no console id found for \(target.oldDevice)")
        }
        let titles = Dictionary(grouping: person.saves.filter { $0.chosen != nil }, by: \.title)
        for title in titles.keys.sorted() {
            let plans = titles[title]!
            guard plans.count == 1, let chosen = plans[0].chosen, let hash = chosen.fingerprint.hash else {
                report.skipped.append("\(title): \(plans.count) saves planned for one person, none written")
                continue
            }
            let inHistory = "save of \(title): already in Potoo's history"
            guard try await !isKnown(Digest(hash), of: TitleID(title), slot: target.slot, in: saves) else {
                report.skipped.append(inHistory)
                continue
            }
            let folder = scratch.appendingPathComponent(title, isDirectory: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            var put: [SaveVersion] = []
            for part in try SaveStaging.parts(of: chosen, from: snapshot, into: folder) {
                let found = FoundSave(title: TitleID(title), source: .nxnative, player: nil, kind: part.kind, digest: part.digest, saved: chosen.fingerprint.saved ?? Date(), bytes: part.bytes, folder: part.folder)
                if let version = try await saves.importSave(found, of: TitleID(title), slot: target.slot) { put.append(version) }
            }
            guard let version = put.first else {
                report.skipped.append(inHistory)
                continue
            }
            report.saves[TitleID(title)] = version
            try await keepOlderCopies(of: plans[0], on: target, in: saves, scratch: scratch, report: &report)
        }
        for (title, shared) in Dictionary(grouping: person.consoleUsers.sharedIDs, by: \.title) {
            let ids = Set(shared.map(\.high))
            guard ids.count == 1, let id = ids.first else {
                report.skipped.append("\(title): the old cloud names \(ids.count) console users, none kept")
                continue
            }
            var policy = await saves.policy(of: TitleID(title))
            if policy.consoleUser != id {
                policy.consoleUser = id
                policy.chosen = Date()
                try await saves.setPolicy(policy)
            }
            report.consoleUsers[TitleID(title)] = id
        }
        var records: [PlayRecord] = []
        var notInstalled = Set<TitleID>()
        var noDevice = Set<String>()
        for session in person.play.sessions {
            guard let device = target.newDevices[session.oldDevice] else {
                noDevice.insert(session.oldDevice)
                continue
            }
            guard let build = gameBuild(session.title) else {
                notInstalled.insert(session.title)
                continue
            }
            records.append(session.record(device: device, gameBuild: build))
        }
        report.skipped += noDevice.sorted().map { "play on \($0): converted on that device's own run" }
        report.skipped += notInstalled.sorted().map { "play of \($0.rawValue): not installed here; install it and run again" }
        report.playRecords = try await play.importRecords(records)
        await writeSettings(of: person, on: target.oldDevice, into: settings, engineSetting: engineSetting, installed: { gameBuild($0) != nil }, report: &report)
        return report
    }

    private func isKnown(_ digest: Digest, of title: TitleID, slot: UserSlot, in saves: any Saves) async throws -> Bool {
        for part in await saves.parts(of: title, for: slot) {
            if try await saves.lineage(of: title, part: part).version(of: digest) != nil { return true }
        }
        return false
    }

    private func keepOlderCopies(of save: SavePlan, on target: ConversionTarget, in saves: any Saves, scratch: URL, report: inout ConversionReport) async throws {
        let title = TitleID(save.title)
        for alternative in save.alternatives {
            let copy = alternative.copy
            guard copy.origin == .device, copy.source == target.oldDevice else {
                report.skipped.append("\(save.title): the older copy from \(copy.source) is kept on that device's own run")
                continue
            }
            guard let hash = copy.fingerprint.hash else { continue }
            let folder = scratch.appendingPathComponent("\(save.title)-kept-\(hash)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let kinds = Set(await saves.parts(of: title, for: target.slot).map(\.kind))
            for part in try SaveStaging.parts(of: copy, from: snapshot, into: folder) {
                let kind = kinds.count == 1 ? kinds.first! : part.kind
                try await saves.keepOutsideSave(part.folder, of: title, part: SavePart(kind, of: target.slot), digest: part.digest, taken: copy.fingerprint.saved ?? Date())
                report.kept[title, default: []].append(part.digest)
            }
        }
    }
}
