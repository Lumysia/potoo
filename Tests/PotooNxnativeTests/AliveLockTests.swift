import Foundation
import Testing
@testable import PotooKeeping
@testable import PotooNxnative

struct AliveLockTests {
    @Test func aLockLetGoIsFreeThoughAProcessBeingStartedStillHasACopy() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-lock-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data().write(to: file)
        let lock = AliveLock(file: file), held = try lock.hold()
        let copy = FileHandle(fileDescriptor: dup(held.fileDescriptor), closeOnDealloc: true)
        defer { try? copy.close() }
        #expect(lock.isHeld)
        AliveLock.letGo(held)
        #expect(!lock.isHeld)
    }
}
