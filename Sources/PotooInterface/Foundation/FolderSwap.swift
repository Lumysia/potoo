import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// Puts a finished file or folder in the place of another on the same volume.
public enum FolderSwap {
    /// Puts `new` at `place`. What was there is deleted only once the new one is in, in one step
    /// where the system can exchange two names, so an app killed at any moment leaves one of the
    /// two whole.
    public static func put(_ new: URL, at place: URL) throws(Reason) {
        let manager = FileManager.default
        do {
            guard manager.fileExists(atPath: place.path) else { return try manager.moveItem(at: new, to: place) }
            if exchange(new, place) {
                try? manager.removeItem(at: new)
                return
            }
            let old = place.deletingLastPathComponent().appendingPathComponent(".replaced-\(UUID().uuidString)")
            try manager.moveItem(at: place, to: old)
            do {
                try manager.moveItem(at: new, to: place)
            } catch {
                try manager.moveItem(at: old, to: place)
                throw error
            }
            try? manager.removeItem(at: old)
        } catch {
            throw Reason(error)
        }
    }

    private static func exchange(_ one: URL, _ other: URL) -> Bool {
        #if canImport(Darwin)
        renamex_np(one.path, other.path, UInt32(RENAME_SWAP)) == 0
        #else
        false
        #endif
    }
}
