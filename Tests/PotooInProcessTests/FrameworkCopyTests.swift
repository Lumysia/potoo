import Foundation
import PotooInterface
import Testing
@testable import PotooInProcess

@Suite(.serialized) struct FrameworkCopyTests {
    @Test func eachSessionLoadsAFreshCopyAndEarlierCopiesGo() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("framework-copy-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let framework = root.appendingPathComponent("build/DmGame.framework", isDirectory: true)
        try FileManager.default.createDirectory(at: framework.appendingPathComponent("dm"), withIntermediateDirectories: true)
        try Data("code".utf8).write(to: framework.appendingPathComponent("DmGame"))
        try Data("rows".utf8).write(to: framework.appendingPathComponent("dm/launcher.json"))
        let copies = root.appendingPathComponent("copies", isDirectory: true)

        let first = try FrameworkCopy.fresh(of: framework, in: copies)
        let second = try FrameworkCopy.fresh(of: framework, in: copies)
        #expect(first != second)
        #expect(second.lastPathComponent == "DmGame.framework")
        #expect(try Data(contentsOf: second.appendingPathComponent("dm/launcher.json")) == Data("rows".utf8))
        #expect(!FileManager.default.fileExists(atPath: first.path))
        #expect(try Data(contentsOf: framework.appendingPathComponent("DmGame")) == Data("code".utf8))
    }

    @Test func theEnvironmentIsTheSessionsAlone() {
        setenv("DM_ROOM_PICTURE", "/earlier/picture.jpg", 1)
        setenv("POTOO_TEST_KEEP", "kept", 1)
        defer { unsetenv("POTOO_TEST_KEEP"); unsetenv("DM_USER") }
        FrameworkCopy.replaceEnvironment("DM_", with: ["DM_USER": "2"])
        #expect(getenv("DM_ROOM_PICTURE") == nil)
        #expect(getenv("DM_USER").map { String(cString: $0) } == "2")
        #expect(getenv("POTOO_TEST_KEEP").map { String(cString: $0) } == "kept")
    }
}
