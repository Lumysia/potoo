#if canImport(Darwin)
import Darwin
import Foundation
import NxnativeSaveSync
import PotooInterface

extension SaveStore {
    /// Goes through what sending a save does: put where none is, refused where one is, replaced, and read back.
    func tryOut(_ folder: URL) throws(Reason) {
        let work = places.caches.appendingPathComponent("trial-\(UUID().uuidString)", isDirectory: true)
        try create(work)
        let there = folder.appendingPathComponent("trial-\(UUID().uuidString)")
        defer {
            try? FileManager.default.removeItem(at: work)
            unlink(there.path)
        }
        let saves = [Data("first".utf8), Data("second".utf8)], files = saves.indices.map { work.appendingPathComponent("\($0)") }
        do {
            for (save, file) in zip(saves, files) { try save.write(to: file) }
        } catch {
            throw Reason(error)
        }
        let back = work.appendingPathComponent("back")
        func store(_ file: URL, over expected: ss_cloud_id, _ outcome: Int, _ step: String) throws(Reason) {
            var expected = expected
            let result = front_save_sync_store(file.path, there.path, &expected)
            guard result == Int32(outcome) else { throw unfit(step, result) }
        }
        func fetch(_ save: Data, _ step: String) throws(Reason) -> ss_cloud_id {
            var found = ss_cloud_id()
            let result = front_save_sync_fetch(there.path, back.path, &found)
            guard result == 1, (try? Data(contentsOf: back)) == save else { throw unfit(step, result) }
            return found
        }
        try store(files[0], over: ss_cloud_id(), Int(SS_STORE_OK), "put")
        let first = try fetch(saves[0], "read")
        try store(files[1], over: ss_cloud_id(), Int(SS_STORE_STALE), "keep")
        try store(files[1], over: first, Int(SS_STORE_OK), "replace")
        _ = try fetch(saves[1], "read-again")
    }

    private func unfit(_ step: String, _ result: Int32) -> Reason {
        Reason.saveFolderUnfit.with(["step": step, "result": String(result), "errno": String(errno)])
    }
}
#endif
