#if canImport(Darwin)
import Darwin
import Foundation
import NxnativeSaveSync
import PotooInterface

struct SaveStore: Sendable {
    let places: NxnativePlaces
    var cloudWait: Duration = .seconds(10)

    func base(of title: TitleID) -> URL {
        places.title(title).appendingPathComponent("save", isDirectory: true)
    }

    func folder(of title: TitleID, slot: UserSlot) -> URL {
        let base = base(of: title)
        return slot == .primary ? base : URL(fileURLWithPath: base.path + "_user\(slot.rawValue)", isDirectory: true)
    }

    func report(of title: TitleID, slot: UserSlot, cloudFolder: URL) throws(Reason) -> SaveReport {
        let local = folder(of: title, slot: slot)
        let pending = PendingSave.read(beside: local)
        guard slot == .primary else {
            if let pending { return SaveReport(local: pending.version, cloud: nil) }
            return SaveReport(local: try version(of: local), cloud: nil)
        }
        var line = [CChar](repeating: 0, count: 1024)
        let waited = Int32(cloudWait.components.seconds * 1000)
        let status = line.withUnsafeMutableBufferPointer { buffer in
            save_sync_report_user(local.path, title.rawValue, cloudFolder.path, 0, waited, buffer.baseAddress, buffer.count)
        }
        guard status == 0 else { throw Reason.damagedFile.with(["save": "local"]) }
        return try SaveReportLine(String(cString: line)).report(pending: pending)
    }

    func exportCloud(of title: TitleID, slot: UserSlot, cloudFolder: URL, to target: URL) throws(Reason) {
        let bundle = SaveReportLine.bundle(of: title, slot: slot, in: cloudFolder)
        try create(target)
        var meta = ss_meta()
        switch ss_read(bundle.path, target.path, &meta) {
        case Int32(SS_READ_OK): return
        case Int32(SS_READ_MALFORMED): throw Reason.damagedFile.with(["save": "cloud"])
        default: throw Reason.cloudUnavailable
        }
    }

    func send(of title: TitleID, slot: UserSlot, cloudFolder: URL) throws(Reason) -> Bool {
        guard slot == .primary else { return true }
        return save_sync_send_user(folder(of: title, slot: slot).path, title.rawValue, cloudFolder.path, 0) == 1
    }

    func exportLocal(of title: TitleID, slot: UserSlot, to target: URL) throws(Reason) {
        try locked(title) { () throws(Reason) in
            let live = folder(of: title, slot: slot)
            if let pending = PendingSave.read(beside: live) {
                guard let started = pending.version else { throw Reason.notFound.with(["save": "local"]) }
                guard let start = StartCopies.find(beside: live, hash: started.digest.rawValue) else { throw Reason.damagedFile.with(["save": "start-copy"]) }
                try SaveCopy.clone(start, into: target)
                return
            }
            try create(target)
            let copy = Self.copy(in: target)
            guard dm_fs_snapshot_committed(live.path, copy.path) == 0 else {
                let failure = errno
                ss_discard_snapshot(copy.path)
                throw Reason(POSIXError(.init(rawValue: failure) ?? .EIO))
            }
        }
    }

    func restore(of title: TitleID, slot: UserSlot, from source: URL) throws(Reason) -> SaveVersion {
        try locked(title) { () throws(Reason) in
            let live = folder(of: title, slot: slot)
            let copy = Self.copy(in: source)
            for suffix in SaveCopy.parts {
                try replace(URL(fileURLWithPath: live.path + suffix), with: URL(fileURLWithPath: copy.path + suffix))
            }
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: live.path + ".pending"))
            guard let restored = try version(of: live) else { throw Reason.notFound.with(["save": "restored"]) }
            return restored
        }
    }

    func hash(of save: URL) throws(Reason) -> String? {
        try version(of: save)?.digest.rawValue
    }

    private func version(of save: URL) throws(Reason) -> SaveVersion? {
        var meta = ss_meta()
        guard ss_scan(save.path, &meta) == 0 else { throw Reason.damagedFile.with(["save": "local"]) }
        guard meta.files > 0 else { return nil }
        return SaveVersion(digest: Digest(Self.text(meta.hash)), modified: Date(timeIntervalSince1970: TimeInterval(meta.saved)))
    }

    private func locked<Result>(_ title: TitleID, _ body: () throws(Reason) -> Result) throws(Reason) -> Result {
        try create(places.title(title))
        var token: UInt64 = 0
        switch save_store_acquire_temp(base(of: title).path, &token) {
        case Int32(SS_LOCK_OK): break
        case Int32(SS_LOCK_BUSY): throw Reason.busy
        default: throw Reason(POSIXError(.init(rawValue: errno) ?? .EIO))
        }
        defer { save_store_release(token) }
        return try body()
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

    private func create(_ folder: URL) throws(Reason) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw Reason(error)
        }
    }

    private static func copy(in folder: URL) -> URL {
        folder.appendingPathComponent("save", isDirectory: true)
    }

    private static func text<T>(_ tuple: T) -> String {
        withUnsafeBytes(of: tuple) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
#endif
