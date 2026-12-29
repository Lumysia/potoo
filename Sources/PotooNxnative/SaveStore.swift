#if canImport(Darwin)
import Darwin
import Foundation
import NxnativeSaveSync
import PotooInterface

struct SaveStore: Sendable {
    let places: NxnativePlaces
    var cloudWait: Duration = .seconds(10)

    private static let noCloud = "0"
    private static let anyTitle = "0100000000000000"

    func base(of title: TitleID) -> URL {
        places.title(title).appendingPathComponent(SaveCopy.name, isDirectory: true)
    }

    func folder(of title: TitleID, part: SavePart) throws(Reason) -> URL {
        let path = try Self.path { save_sync_part_dir(base(of: title).path, part.engineNumber, $0, $1) == 0 }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    func report(of title: TitleID, part: SavePart, cloud: SaveCloudPlace?) throws(Reason) -> SaveReport {
        let local = try folder(of: title, part: part)
        if UnfinishedPull.isLeft(beside: local) { try? locked(title, part) { live throws(Reason) in try settlePull(of: live, part) } }
        func compared() throws(Reason) -> SaveReport {
            try line(of: local, title: title.rawValue, part: part, cloud: cloud, saveNamed: "local").report(pending: PendingSave.read(beside: local))
        }
        var report = try compared()
        guard let cloud, cloud.folder(of: part) != nil else { return report }
        let file = try cloudFile(of: title, part: part, in: cloud)
        if report.cloud == nil {
            switch try damage(of: file) {
            case .none: break
            case .whole:
                report = try compared()
                guard report.cloud != nil else { throw Reason.cloudUnavailable.with(["save": "changing"]) }
            case .damaged(let digest): report.cloudDamage = digest
            }
        }
        report.agreed = AgreedSave.read(beside: local, with: file.lastPathComponent)
        return report
    }

    private enum CloudFile {
        case none
        case whole
        case damaged(Digest)
    }

    private func damage(of file: URL) throws(Reason) -> CloudFile {
        let work = places.caches.appendingPathComponent("reading-\(UUID().uuidString)", isDirectory: true)
        try create(work)
        defer { try? FileManager.default.removeItem(at: work) }
        let copy = work.appendingPathComponent("cloud.dmsync")
        switch front_save_sync_fetch(file.path, copy.path, nil) {
        case 1: break
        case 0: return .none
        default: throw Reason.cloudUnavailable
        }
        var digest = [CChar](repeating: 0, count: Int(SAVE_SYNC_DAMAGE))
        switch save_sync_damage(copy.path, &digest) {
        case 1: return .damaged(Digest(String(cString: digest)))
        case 0: return .whole
        default: throw Reason.cloudUnavailable
        }
    }

    func exportCloud(of title: TitleID, part: SavePart, cloud: SaveCloudPlace, expecting digest: Digest, to target: URL) throws(Reason) {
        let bundle = try cloudFile(of: title, part: part, in: cloud)
        try create(target)
        var meta = ss_meta()
        switch ss_read(bundle.path, target.path, &meta) {
        case Int32(SS_READ_OK):
            guard Self.digest(meta) == digest else { throw Reason.cloudChanged }
        case Int32(SS_READ_MALFORMED): throw Reason.damagedFile.with(["save": "cloud"])
        default: throw Reason.cloudUnavailable
        }
    }

    func send(of title: TitleID, part: SavePart, cloud: SaveCloudPlace, over known: Digest?) throws(Reason) -> Bool {
        let live = try folder(of: title, part: part)
        guard let folder = cloud.folder(of: part) else { return true }
        let file = try cloudFile(of: title, part: part, in: cloud), allowed = AgreedSave.damage(beside: live, with: file.lastPathComponent)
        if known != nil || AgreedSave.isElsewhere(beside: live, than: file) { try allowSend(of: title, part: part, over: known, damage: allowed, in: cloud) }
        guard Self.naming(cloud.people, replacing: allowed, { save_sync_send_user(live.path, title.rawValue, folder.path, part.engineNumber) == 1 }) else { return false }
        let sent = try report(of: title, part: part, cloud: cloud)
        return sent.local?.digest == sent.cloud?.digest
    }

    /// While the game has the save open, only a copy of one of its commits can be sent.
    func send(copy: URL, of title: TitleID, part: SavePart, cloud: SaveCloudPlace) throws(Reason) -> Bool {
        let live = try folder(of: title, part: part)
        guard let folder = cloud.folder(of: part) else { return true }
        let allowed = AgreedSave.damage(beside: live, with: try cloudFile(of: title, part: part, in: cloud).lastPathComponent)
        return Self.naming(cloud.people, replacing: allowed) { save_sync_send_copy(live.path, SaveCopy.save(in: copy).path, title.rawValue, folder.path, part.engineNumber) == 1 }
    }

    /// A save is sent only over the cloud copy it follows, or the damaged file the player gave up, which this notes down. The first save sent takes the note's place, so a file that breaks later is another question.
    func allowSend(of title: TitleID, part: SavePart, over digest: Digest?, damage: Digest?, in cloud: SaveCloudPlace) throws(Reason) {
        let live = try folder(of: title, part: part), file = try cloudFile(of: title, part: part, in: cloud)
        try create(live.deletingLastPathComponent())
        do {
            try Data(("base\t\(digest?.rawValue ?? "")\nfile\t\(file.lastPathComponent)\n" + (damage.map { "damage\t\($0.rawValue)\n" } ?? "")).utf8).write(to: SaveCopy.piece(".sync", of: live), options: .atomic)
        } catch {
            throw Reason(error)
        }
    }

    func exportLocal(of title: TitleID, part: SavePart, to target: URL) throws(Reason) {
        try locked(title, part) { live throws(Reason) in
            try settlePull(of: live, part)
            if let pending = PendingSave.read(beside: live) {
                guard let start = try startCopy(pending, of: live) else { throw Reason.notFound.with(["save": "local"]) }
                try SaveCopy.clone(start, into: target)
                return
            }
            try create(target)
            let copy = SaveCopy.save(in: target)
            guard dm_fs_snapshot_committed(live.path, copy.path) == 0 else {
                let failure = errno
                ss_discard_snapshot(copy.path)
                throw Reason(POSIXError(.init(rawValue: failure) ?? .EIO))
            }
            for suffix in SaveCopy.pieces { try? FileManager.default.removeItem(at: SaveCopy.piece("_device" + suffix, of: copy)) }
        }
    }

    func restore(of title: TitleID, part: SavePart, from source: URL) throws(Reason) -> SaveVersion {
        guard FileManager.default.fileExists(atPath: SaveCopy.save(in: source).path) else { throw Reason.notFound.with(["save": "backup"]) }
        let work = places.caches.appendingPathComponent("restoring-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: work) }
        try SaveCopy.clone(source, into: work)
        let bundle = work.appendingPathComponent("save.dmsync")
        var meta = ss_meta()
        guard ss_pack(SaveCopy.save(in: work).path, title.rawValue, bundle.path, &meta) == 0 else { throw Self.failure() }
        return try locked(title, part) { live throws(Reason) in
            try? settlePull(of: live, part)
            switch Self.naming([:], { save_sync_replace(live.path, part.engineNumber, bundle.path) }) {
            case 0: break
            case -1: throw Self.failure()
            default: throw UnfinishedPull.unreadable
            }
            try? FileManager.default.removeItem(at: SaveCopy.piece(".pending", of: live))
            guard let restored = try version(of: live) else { throw Reason.notFound.with(["save": "restored"]) }
            return restored
        }
    }

    static let deviceBundle = "device.dmsync"

    static func digest(_ meta: ss_meta) -> Digest {
        Digest(withUnsafeBytes(of: meta.hash) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) })
    }

    static func failure() -> Reason {
        Reason(POSIXError(.init(rawValue: errno) ?? .EIO))
    }

    func erase(_ title: TitleID, part: SavePart) throws(Reason) {
        let manager = FileManager.default
        guard manager.fileExists(atPath: places.title(title).path) else { return }
        try locked(title, part) { live throws(Reason) in
            for suffix in SaveCopy.allPieces {
                let piece = SaveCopy.piece(suffix, of: live)
                guard manager.fileExists(atPath: piece.path) else { continue }
                do {
                    try manager.removeItem(at: piece)
                } catch {
                    throw Reason(error)
                }
            }
        }
    }

    func holdsDevice(_ title: TitleID, for person: PersonRef?, first: PersonRef?) throws(Reason) -> Bool {
        try DeviceSaveHolder(live: try folder(of: title, part: .device)).isHeld(by: DeviceSaveHolder.name(of: person), first: DeviceSaveHolder.name(of: first))
    }

    func holdDevice(_ title: TitleID, for person: PersonRef?, first: PersonRef?) throws(Reason) {
        try locked(title, .device) { live throws(Reason) in
            try settlePull(of: live, .device)
            try DeviceSaveHolder(live: live).hold(for: DeviceSaveHolder.name(of: person), first: DeviceSaveHolder.name(of: first))
        }
    }

    private func settlePull(of live: URL, _ part: SavePart) throws(Reason) {
        guard Self.naming([:], { save_sync_settle_pull(live.path, part.engineNumber) }) == 0 else { throw UnfinishedPull.unreadable }
    }

    func hash(of save: URL) throws(Reason) -> String? {
        try version(of: save)?.digest.rawValue
    }

    func version(of save: URL) throws(Reason) -> SaveVersion? {
        try line(of: save, title: Self.anyTitle, part: .player(.primary), cloud: nil, saveNamed: "local").report().local
    }

    /// Throws when the folder is gone, since the engine would make it again, and a folder that is gone isn't one without saves.
    func cloudFile(of title: TitleID, part: SavePart, in cloud: SaveCloudPlace) throws(Reason) -> URL {
        guard let folder = cloud.folder(of: part) else { throw Reason.notFound.with(["save": "cloud"]) }
        guard FolderPresence.of(folder) == .connected else { throw Reason.cloudUnavailable.with(["step": "folder"]) }
        let path = try Self.path { buffer, size in
            Self.naming(cloud.people) { save_sync_cloud_file(title.rawValue, folder.path, part.engineNumber, buffer, size) == 1 }
        }
        return URL(fileURLWithPath: path)
    }

    func startCopy(_ pending: PendingSave, of live: URL) throws(Reason) -> URL? {
        guard let started = pending.version else { return nil }
        guard let start = StartCopies.find(beside: live, hash: started.digest.rawValue) else { throw Reason.damagedFile.with(["save": "start-copy"]) }
        return start
    }

    func locked<Result>(_ title: TitleID, _ part: SavePart, _ body: (URL) throws(Reason) -> Result) throws(Reason) -> Result {
        try create(places.title(title))
        let live = try folder(of: title, part: part)
        var token: UInt64 = 0
        switch save_store_acquire_temp(live.path, &token) {
        case Int32(SS_LOCK_OK): break
        case Int32(SS_LOCK_BUSY): throw Reason.busy
        default: throw Reason(POSIXError(.init(rawValue: errno) ?? .EIO))
        }
        defer { save_store_release(token) }
        return try body(live)
    }

    func create(_ folder: URL) throws(Reason) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw Reason(error)
        }
    }

    private func line(of save: URL, title: String, part: SavePart, cloud: SaveCloudPlace?, saveNamed name: String) throws(Reason) -> SaveReportLine {
        var line = [CChar](repeating: 0, count: 1024)
        let waited = Int32(cloudWait.components.seconds * 1000)
        let status = line.withUnsafeMutableBufferPointer { buffer in
            Self.naming(cloud?.people ?? [:]) {
                save_sync_report_user(save.path, title, cloud?.folder(of: part)?.path ?? Self.noCloud, part.engineNumber, waited, buffer.baseAddress, buffer.count)
            }
        }
        guard status == 0 else { throw Reason.damagedFile.with(["save": name]) }
        return SaveReportLine(String(cString: line))
    }

    static func naming<Result>(_ people: [UserSlot: PersonRef], replacing damage: Digest? = nil, _ call: () -> Result) -> Result {
        save_sync_people(SaveStems.users(people))
        save_sync_replaceable(damage?.rawValue)
        defer {
            save_sync_people(nil)
            save_sync_replaceable(nil)
        }
        return call()
    }

    private static func path(_ write: (UnsafeMutablePointer<CChar>?, Int) -> Bool) throws(Reason) -> String {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard buffer.withUnsafeMutableBufferPointer({ write($0.baseAddress, $0.count) }) else { throw Reason.notFound.with(["save": "path"]) }
        return String(cString: buffer)
    }
}
#endif
