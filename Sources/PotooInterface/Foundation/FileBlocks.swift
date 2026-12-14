import Foundation

extension FileHandle {
    /// Reads up to `count` bytes as `read(upToCount:)` does, but on Apple platforms inside its own
    /// autorelease pool: there each block is also kept by the pool, and a loop over a large file
    /// that never drains one holds every block it read until the loop ends.
    public func readBlock(upToCount count: Int) throws -> Data? {
        #if canImport(ObjectiveC)
        try autoreleasepool { try read(upToCount: count) }
        #else
        try read(upToCount: count)
        #endif
    }
}
