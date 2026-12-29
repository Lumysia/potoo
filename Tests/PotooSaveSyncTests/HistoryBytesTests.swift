import Foundation
import PotooInterface
import PotooSaveSync
import Testing

/// What other devices and older versions of Potoo read, so it stays as it is to the byte.
@Suite struct HistoryBytesTests {
    @Test func aHistoryFileStaysTheSameToTheByte() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-history-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let played = SaveLineageEntry(id: "a", title: "0100f00d00010000", part: .player(.primary), digest: "sha256:d1", parents: [], device: "phone", gameBuild: "build", at: at, origin: .played)
        let chosen = SaveLineageEntry(id: "b", title: "0100f00d00010000", part: .device, digest: "sha256:d2", parents: ["a", "z"], device: "phone", peer: "peer", gameBuild: "build", at: at, origin: .chosen, source: "z")
        try await HistoryWriter(PlainFiles()).append(played, owner: .person("person-1"), by: played.device, in: folder)
        try await HistoryWriter(PlainFiles()).append(chosen, owner: .device(of: "person-1"), by: chosen.device, in: folder)
        let written = try FileManager.default.subpathsOfDirectory(atPath: folder.path).sorted()
        #expect(written == ["lineage", "lineage/phone.lineage"])
        #expect(try String(contentsOf: folder.appendingPathComponent("lineage/phone.lineage"), encoding: .utf8) == """
        {"format":"potoo.save-lineage","version":2}
        {"entry":{"at":1800000000000,"device":"phone","digest":"sha256:d1","gameBuild":"build","id":"a","origin":"played","parents":[],"slot":1,"title":"0100F00D00010000"},"owner":"p_a5473cbf0c8ee48b"}
        {"entry":{"at":1800000000000,"device":"phone","digest":"sha256:d2","gameBuild":"build","id":"b","origin":"chosen","parents":["a","z"],"peer":"peer","slot":0,"source":"z","title":"0100F00D00010000"},"owner":"p_a5473cbf0c8ee48b/device"}

        """)
    }
}
