import Foundation
import PotooSystem
import Testing

struct HostRunFileTests {
    @Test func aRunningHostSaysWhenItStartedUntilItsHoldEnds() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let file = HostRunFile(home: home)
        #expect(file.started() == nil)

        let started = Date(timeIntervalSince1970: 1_800_000_000)
        var hold = file.hold(started: started)
        #expect(hold != nil)
        #expect(file.started() == started)
        #expect(file.hold(started: Date()) == nil)

        hold = nil
        #expect(file.started() == nil)
        let again = file.hold(started: started.addingTimeInterval(60))
        #expect(again != nil)
        #expect(file.started() == started.addingTimeInterval(60))
    }

    @Test func aBuildsFolderIsHeldByOneHostAtATime() throws {
        let builds = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: builds, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: builds) }
        let use = HostRunFile(builds: builds)
        #expect(!use.isHeld)
        let home = HostRunFile(home: builds).hold(started: Date())
        #expect(home != nil && !use.isHeld)

        var hold = use.hold(started: Date())
        #expect(hold != nil && use.isHeld)
        #expect(HostRunFile(builds: builds).hold(started: Date()) == nil)

        hold = nil
        #expect(!use.isHeld && use.hold(started: Date()) != nil)
    }
}
