import Foundation
import PotooInterface
import Testing
@testable import PotooKeeping
@testable import PotooNxnative

@Suite struct SaveReportLineTests {
    @Test func readsBothSavesFromTheEnginesLine() throws {
        let line = "sync=1 cloud=1 local=0a1b saved=1700000000 files=3 size=4096 chash=9f8e csaved=1700000500 cfiles=3 csize=4100 cdevice=iPhone17,1 sametitle=1 conflict=1 pull=0"
        let report = try SaveReportLine(line).report()
        #expect(report.local == SaveVersion(digest: "0a1b", modified: Date(timeIntervalSince1970: 1_700_000_000)))
        #expect(report.cloud == SaveVersion(digest: "9f8e", modified: Date(timeIntervalSince1970: 1_700_000_500)))
    }

    @Test func noSaveOnASideIsNil() throws {
        let report = try SaveReportLine("sync=1 cloud=0 local=- saved=0 files=0 size=0 chash=- csaved=0 cfiles=0 csize=0 cdevice=- sametitle=0 conflict=0 pull=0").report()
        #expect(report.local == nil)
        #expect(report.cloud == nil)
    }

    @Test func aCloudThatCouldNotBeReadIsUnavailable() {
        #expect(throws: Reason.cloudUnavailable) { try SaveReportLine("sync=1 cloud=-1 local=- saved=0 chash=- csaved=0").report() }
    }

    @Test func aSessionThatNeverReachedItsFirstFrameReportsTheSaveItStartedFrom() throws {
        let save = FileManager.default.temporaryDirectory.appendingPathComponent("pending-\(UUID().uuidString)/save", isDirectory: true)
        try FileManager.default.createDirectory(at: save.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: save.deletingLastPathComponent()) }
        #expect(PendingSave.read(beside: save) == nil)
        try Data("0123456789abcdef0123456789abcdef\n".utf8).write(to: URL(fileURLWithPath: save.path + ".pending"))
        let pending = try #require(PendingSave.read(beside: save))
        let report = try SaveReportLine("sync=1 cloud=1 local=ffff saved=5 chash=- csaved=0").report(pending: pending)
        #expect(report.local?.digest == "0123456789abcdef0123456789abcdef")
        try Data("none\n".utf8).write(to: URL(fileURLWithPath: save.path + ".pending"))
        #expect(try SaveReportLine("sync=1 cloud=1 local=ffff saved=5 chash=- csaved=0").report(pending: PendingSave.read(beside: save)).local == nil)
    }

    @Test func theAgreedSaveIsReadOnlyForTheCloudFileItWasNotedFor() throws {
        let save = FileManager.default.temporaryDirectory.appendingPathComponent("agreed-\(UUID().uuidString)", isDirectory: true)
        let note = URL(fileURLWithPath: save.path + ".sync"), base = "0123456789abcdef0123456789abcdef"
        defer { try? FileManager.default.removeItem(at: note) }
        func read(_ text: String) throws -> Digest? {
            try Data(text.utf8).write(to: note)
            return AgreedSave.read(beside: save, with: "ana.dmsync")
        }
        #expect(AgreedSave.read(beside: save, with: "ana.dmsync") == nil)
        #expect(try read("# save sync: a note\nbase\t\(base)\ncloud\tx\ntitle\tT\nuser\t0\nfile\tana.dmsync\n") == Digest(base))
        #expect(try read("base\t\(base)\nfile\tana.dmsync\n") == Digest(base))
        #expect(try read("base\t\nfile\tana.dmsync\n") == nil)
        #expect(try read("base\t\(base)\nfile\tbo.dmsync\n") == nil)
        #expect(try read("base\t\(base)\n") == nil)
        #expect(try read("base\t\(base.dropLast())\nfile\tana.dmsync\n") == nil)
        #expect(try read("base\t\(base)\nbase\t\(base)\nfile\tana.dmsync\n") == nil)
    }
}
