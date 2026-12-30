import Dispatch
import Foundation
import PotooInterface

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// A lock a game holds through the file it was started with, so it is free only once the game and
/// everything it started are gone, whoever is there to see it. Looking takes it shared, so one who looks is never taken for a holder by another.
package struct AliveLock: Sendable {
    package let file: URL

    package init(file: URL) {
        self.file = file
    }

    package func hold() throws(Reason) -> FileHandle {
        guard let handle = FileHandle(forUpdatingAtPath: file.path) else { throw Reason.notFound.with(["file": file.lastPathComponent]) }
        guard flock(handle.fileDescriptor, LOCK_EX | LOCK_NB) == 0 else {
            try? handle.close()
            throw Reason.busy
        }
        return handle
    }

    /// Ends a hold for everyone who has it. Closing alone leaves the lock with any process being started at that moment, until its program runs.
    package static func letGo(_ held: FileHandle) {
        flock(held.fileDescriptor, LOCK_UN)
        try? held.close()
    }

    package var isHeld: Bool {
        let descriptor = open(file.path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        if flock(descriptor, LOCK_SH | LOCK_NB) == 0 {
            flock(descriptor, LOCK_UN)
            return false
        }
        return errno == EWOULDBLOCK
    }

    package func released(_ then: @escaping @Sendable () -> Void) {
        let path = file.path
        DispatchQueue.global(qos: .utility).async {
            let descriptor = open(path, O_RDONLY | O_CLOEXEC)
            if descriptor >= 0 {
                flock(descriptor, LOCK_SH)
                close(descriptor)
            }
            then()
        }
    }
}
