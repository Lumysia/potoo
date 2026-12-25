import Foundation
import PotooInterface
import PotooNxnative

/// One save a session plays: the game writes it in its own folder, and the shared store has the
/// copy every engine starts from.
struct PlayedSave: Codable, Hashable, Sendable {
    var part: SavePart
    var folder: String
    var start: Digest?
    var isSent: Bool
}

struct PlayRecord: Codable, Hashable, Sendable {
    var dataFolder: String
    var saves: [PlayedSave]
}

struct SaveStamp: Hashable, Sendable {
    private var files: [String] = []
    private(set) var latest: Date?

    init(_ folder: URL) {
        let manager = FileManager.default
        for path in ((try? manager.subpathsOfDirectory(atPath: folder.path)) ?? []).sorted() where !path.hasSuffix(".DS_Store") {
            guard let attributes = try? manager.attributesOfItem(atPath: folder.appendingPathComponent(path).path),
                  attributes[.type] as? FileAttributeType == .typeRegular else { continue }
            let modified = attributes[.modificationDate] as? Date ?? .distantPast
            files.append("\(path) \((attributes[.size] as? NSNumber)?.int64Value ?? 0) \(modified.timeIntervalSince1970)")
            latest = max(latest ?? modified, modified)
        }
    }

    var isEmpty: Bool { files.isEmpty }
}

/// Puts the shared store's saves where the game reads them.
struct SavePlacing {
    let plan: SessionPlan
    let kinds: Set<SaveKind>
    let port: MacNativePort
    let home: GameHome
    let folder: SessionFolder
    let saves: any SharedSaves

    private var title: TitleID { plan.build.title }
    private var work: URL { folder.url.appendingPathComponent("placing", isDirectory: true) }

    func place(_ users: [UserSlot: String]) async throws(Reason) -> [PlayedSave] {
        defer { try? FileManager.default.removeItem(at: work) }
        var played: [PlayedSave] = []
        for part in parts {
            let name = folderName(of: part, users: users)
            try await agree(part)
            played.append(PlayedSave(part: part, folder: name, start: try await put(part, into: name), isSent: isSent(part)))
        }
        try setAside(besides: Set(played.map(\.folder)))
        return played
    }

    private var parts: [SavePart] {
        let slots = kinds.contains(.player) ? Set(plan.users.keys).union([plan.userSlot]).sorted() : []
        return slots.map(SavePart.player) + (kinds.contains(.device) ? [.device] : [])
    }

    private func folderName(of part: SavePart, users: [UserSlot: String]) -> String {
        switch part {
        case .player(let slot): users[slot] ?? ""
        case .device: port.separatesDeviceSave ? GameHome.deviceSave : users[plan.userSlot] ?? ""
        }
    }

    private func isSent(_ part: SavePart) -> Bool {
        plan.saves.cloud?.owner(of: part) != nil && plan.saves.starts[part]?.choice != .offline
    }

    /// The rules `EngineRuntime.start` sets for the cloud.
    private func agree(_ part: SavePart) async throws(Reason) {
        guard let cloud = plan.saves.cloud, isSent(part) else { return }
        let report = try await saves.saveReport(of: title, part: part, cloud: cloud)
        if let start = plan.saves.starts[part] {
            guard report.cloud?.digest == start.against else { throw Reason.cloudChanged }
            if start.choice == .cloud, let against = start.against, report.local?.digest != against { try await take(part, against, from: cloud) }
            try await saves.allowSend(of: title, part: part, over: start.against, in: cloud)
        } else if report.local == nil, let version = report.cloud {
            try await take(part, version.digest, from: cloud)
            try await saves.allowSend(of: title, part: part, over: version.digest, in: cloud)
        }
    }

    private func take(_ part: SavePart, _ digest: Digest, from cloud: SaveCloudPlace) async throws(Reason) {
        let copy = work.appendingPathComponent("cloud-\(part.rawValue)", isDirectory: true)
        try await saves.exportCloudSave(of: title, part: part, cloud: cloud, expecting: digest, to: copy)
        _ = try await saves.restoreSave(of: title, part: part, from: copy)
    }

    private func put(_ part: SavePart, into name: String) async throws(Reason) -> Digest? {
        let live = home.saves.appendingPathComponent(name, isDirectory: true)
        guard let start = try await saves.saveReport(of: title, part: part, cloud: nil).local?.digest else {
            if !SaveStamp(live).isEmpty { try setAside(live) }
            return nil
        }
        let copy = work.appendingPathComponent("local-\(part.rawValue)", isDirectory: true)
        try await saves.exportLocalSave(of: title, part: part, to: copy)
        try keepSize(of: part, from: copy)
        let played = work.appendingPathComponent("played-\(part.rawValue)", isDirectory: true)
        if !SaveStamp(live).isEmpty {
            try folder.copy(live, of: part, into: played)
            guard try await saves.digest(ofSave: SaveCopy.save(in: played)) != start else { return start }
            try setAside(live)
        }
        do {
            if FileManager.default.fileExists(atPath: live.path) { try FileManager.default.removeItem(at: live) }
            try FileManager.default.moveItem(at: SaveCopy.save(in: copy), to: live)
        } catch {
            throw Reason(error)
        }
        return start
    }

    private func keepSize(of part: SavePart, from copy: URL) throws(Reason) {
        let size = SaveCopy.piece(".size", of: SaveCopy.save(in: copy))
        guard FileManager.default.fileExists(atPath: size.path) else { return }
        do {
            try FileManager.default.copyItem(at: size, to: folder.size(of: part))
        } catch {
            throw Reason(error)
        }
    }

    /// The game offers every user it finds a save folder of.
    private func setAside(besides played: Set<String>) throws(Reason) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: home.saves.path)) ?? [] where !played.contains(name) {
            try setAside(home.saves.appendingPathComponent(name, isDirectory: true))
        }
    }

    private func setAside(_ live: URL) throws(Reason) {
        let kept = home.previous.appendingPathComponent(live.lastPathComponent, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: home.previous, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: kept.path) { try FileManager.default.removeItem(at: kept) }
            try FileManager.default.moveItem(at: live, to: kept)
        } catch {
            throw Reason(error)
        }
    }
}

extension SessionFolder {
    var played: URL { url.appendingPathComponent("played.json") }
    var closed: URL { url.appendingPathComponent("closed") }

    func size(of part: SavePart) -> URL { url.appendingPathComponent("start-\(part.rawValue).size") }

    /// A copy as the shared store takes it; the game keeps the save's files but not the console's
    /// size record.
    func copy(_ live: URL, of part: SavePart, into target: URL) throws(Reason) {
        let manager = FileManager.default, save = SaveCopy.save(in: target)
        do {
            try manager.createDirectory(at: target, withIntermediateDirectories: true)
            try manager.copyItem(at: live, to: save)
            let size = size(of: part)
            if manager.fileExists(atPath: size.path) { try manager.copyItem(at: size, to: SaveCopy.piece(".size", of: save)) }
        } catch {
            throw Reason(error)
        }
    }

    func write(_ record: PlayRecord) throws(Reason) {
        do {
            try JSONEncoder().encode(record).write(to: played, options: .atomic)
        } catch {
            throw Reason(error)
        }
    }

    func readPlayed() -> PlayRecord? {
        (try? Data(contentsOf: played)).flatMap { try? JSONDecoder().decode(PlayRecord.self, from: $0) }
    }
}
