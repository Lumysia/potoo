import Foundation
import PotooInterface
import Testing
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

    @Test func eachSlotHasItsOwnCloudFile() {
        let folder = URL(fileURLWithPath: "/clouds/saves", isDirectory: true)
        #expect(SaveReportLine.bundle(of: "0100000000010000", slot: .primary, in: folder).path == "/clouds/saves/0100000000010000/save.dmsync")
        #expect(SaveReportLine.bundle(of: "0100000000010000", slot: UserSlot(rawValue: 3)!, in: folder).path == "/clouds/saves/0100000000010000/save_user3.dmsync")
        #expect(SaveReportLine.bundle(of: "0100000000010000", slot: .primary, in: folder.appendingPathComponent("0100000000010000")).path == "/clouds/saves/0100000000010000/save.dmsync")
    }
}
