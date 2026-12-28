import Foundation
import PotooSessionProgram
import Testing

@Suite struct CloudCheckTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-cloud-check-\(UUID().uuidString)", isDirectory: true)

    private func check(_ folder: URL) throws -> CloudCheck.Report {
        let report = root.appendingPathComponent("report.json")
        CloudCheck(folder: folder, report: report).run()
        return try JSONDecoder().decode(CloudCheck.Report.self, from: Data(contentsOf: report))
    }

    @Test func itLeavesNothingBehind() throws {
        let folder = root.appendingPathComponent("cloud", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let report = try check(folder)
        #expect(report.steps == ["wrote and read first", "wrote and read second", "removed"])
        #expect(report.failure == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    @Test func aFolderItCannotWriteInIsNamedAsTheFailure() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("not-a-folder")
        try Data().write(to: file)
        let report = try check(file)
        #expect(report.steps.isEmpty)
        #expect(report.failure != nil)
    }
}
