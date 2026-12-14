import Foundation
import PotooInterface
import Testing

struct FileDigestTests {
    @Test func hashingAGigabyteFileKeepsMemoryToAFewBlocks() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "digest-\(UUID().uuidString).bin")
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(FileManager.default.createFile(atPath: file.path, contents: nil))
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: 1 << 30)
        try handle.close()
        let before = peakResidentBytes()
        let digest = try Digest.sha256(ofFile: file)
        #expect(digest.rawValue.hasPrefix("sha256:"))
        #expect(peakResidentBytes() - before < 256 << 20)
    }

    private func peakResidentBytes() -> Int {
        var usage = rusage()
        #if canImport(Darwin)
        getrusage(RUSAGE_SELF, &usage)
        return usage.ru_maxrss
        #else
        getrusage(__rusage_who_t(RUSAGE_SELF.rawValue), &usage)
        return usage.ru_maxrss * 1024
        #endif
    }
}
