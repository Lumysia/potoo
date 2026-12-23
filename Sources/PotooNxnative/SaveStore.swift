#if canImport(Darwin)
import Darwin
import Foundation
import NxnativeSaveSync
import PotooInterface

/// The saves of a title on this device, each a folder of its own the engine names, with the
/// engine's own reading, packing and sending of them.
struct SaveStore: Sendable {
    let places: NxnativePlaces
    var cloudWait: Duration = .seconds(10)

    /// A folder the engine takes for no cloud at all.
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
        let line = try line(of: local, title: title.rawValue, part: part, cloud: cloud, saveNamed: "local")
        return try line.report(pending: PendingSave.read(beside: local))
    }

    func exportCloud(of title: TitleID, part: SavePart, cloud: SaveCloudPlace, to target: URL) throws(Reason) {
        let bundle = try cloudFile(of: title, part: part, in: cloud)
        try create(target)
        var meta = ss_meta()
        switch ss_read(bundle.path, target.path, &meta) {
        case Int32(SS_READ_OK): return
        case Int32(SS_READ_MALFORMED): throw Reason.damagedFile.with(["save": "cloud"])
        default: throw Reason.cloudUnavailable
        }
    }

    func send(of title: TitleID, part: SavePart, cloud: SaveCloudPlace) throws(Reason) -> Bool {
        let live = try folder(of: title, part: part)
        return Self.naming(cloud.people) { save_sync_send_user(live.path, title.rawValue, cloud.folder.path, part.engineNumber) == 1 }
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
        try locked(title, part) { live throws(Reason) in
            let copy = SaveCopy.save(in: source)
            guard FileManager.default.fileExists(atPath: copy.path) else { throw Reason.notFound.with(["save": "backup"]) }
            try? settlePull(of: live, part)
            for suffix in SaveCopy.pieces {
                try replace(SaveCopy.piece(suffix, of: live), with: SaveCopy.piece(suffix, of: copy))
            }
            for record in [".pending", ".pull"] { try? FileManager.default.removeItem(at: SaveCopy.piece(record, of: live)) }
            guard let restored = try version(of: live) else { throw Reason.notFound.with(["save": "restored"]) }
            return restored
        }
    }

    func erase(_ title: TitleID, part: SavePart) throws(Reason) {
        let manager = FileManager.default
        guard manager.fileExists(atPath: places.title(title).path) else { return }
        try locked(title, part) { live throws(Reason) in
            for suffix in ["", ".size", ".sync", ".pending", ".pull", "-backups"] {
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

    private func settlePull(of live: URL, _ part: SavePart) throws(Reason) {
        guard Self.naming([:], { save_sync_settle_pull(live.path, part.engineNumber) }) == 0 else { throw UnfinishedPull.unreadable }
    }

    func hash(of save: URL) throws(Reason) -> String? {
        try version(of: save)?.digest.rawValue
    }

    func version(of save: URL) throws(Reason) -> SaveVersion? {
        try line(of: save, title: Self.anyTitle, part: .player(.primary), cloud: nil, saveNamed: "local").report().local
    }

    func cloudFile(of title: TitleID, part: SavePart, in cloud: SaveCloudPlace) throws(Reason) -> URL {
        let path = try Self.path { buffer, size in
            Self.naming(cloud.people) { save_sync_cloud_file(title.rawValue, cloud.folder.path, part.engineNumber, buffer, size) == 1 }
        }
        return URL(fileURLWithPath: path)
    }

    /// The engine's copy of what a session that never showed a frame started from; nil when it
    /// started without a save.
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
                save_sync_report_user(save.path, title, cloud?.folder.path ?? Self.noCloud, part.engineNumber, waited, buffer.baseAddress, buffer.count)
            }
        }
        guard status == 0 else { throw Reason.damagedFile.with(["save": name]) }
        return SaveReportLine(String(cString: line))
    }

    private func replace(_ live: URL, with copy: URL) throws(Reason) {
        let manager = FileManager.default
        let staging = URL(fileURLWithPath: live.path + ".restoring")
        do {
            try? manager.removeItem(at: staging)
            guard manager.fileExists(atPath: copy.path) else {
                if manager.fileExists(atPath: live.path) { try manager.removeItem(at: live) }
                return
            }
            try manager.copyItem(at: copy, to: staging)
            if manager.fileExists(atPath: live.path) {
                _ = try manager.replaceItemAt(live, withItemAt: staging)
            } else {
                try manager.moveItem(at: staging, to: live)
            }
        } catch {
            try? manager.removeItem(at: staging)
            throw Reason(error)
        }
    }

    /// Runs an engine call with who plays as each user known to it.
    static func naming<Result>(_ people: [UserSlot: PersonID], _ call: () -> Result) -> Result {
        save_sync_people(SaveStems.users(people))
        defer { save_sync_people(nil) }
        return call()
    }

    private static func path(_ write: (UnsafeMutablePointer<CChar>?, Int) -> Bool) throws(Reason) -> String {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard buffer.withUnsafeMutableBufferPointer({ write($0.baseAddress, $0.count) }) else { throw Reason.notFound.with(["save": "path"]) }
        return String(cString: buffer)
    }
}
#endif
