import Foundation
import PotooInterface
import Testing
@testable import PotooConsole

/// Runs the import on a real console's system software, kept outside the repo:
/// `POTOO_REAL_SYSTEM_SOFTWARE=<folder> POTOO_REAL_KEYS=<keys file> POTOO_REAL_SYSTEM_OUT=<empty folder>`.
/// The unpacked archives stay in the output folder to compare with another tool's.
enum RealSystemSoftware {
    static let environment = ProcessInfo.processInfo.environment
    static let software = environment["POTOO_REAL_SYSTEM_SOFTWARE"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    static let keys = environment["POTOO_REAL_KEYS"].map { URL(fileURLWithPath: $0) }
    static let output = environment["POTOO_REAL_SYSTEM_OUT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
}

@Suite(.enabled(if: RealSystemSoftware.software != nil && RealSystemSoftware.keys != nil && RealSystemSoftware.output != nil))
struct RealSystemSoftwareTests {
    @Test
    func unpacksARealConsolesSystemData() async throws {
        let output = RealSystemSoftware.output!
        let files = ConsoleSystemFiles(keysFile: output.appendingPathComponent("keys-copy"), systemFolder: output.appendingPathComponent("system", isDirectory: true))
        try await files.importKeys(from: RealSystemSoftware.keys!)
        defer { try? FileManager.default.removeItem(at: output.appendingPathComponent("keys-copy")) }
        let started = ContinuousClock.now
        try await files.importSystemData(from: RealSystemSoftware.software!)
        let state = await files.state()
        let archives = try FileManager.default.contentsOfDirectory(atPath: output.appendingPathComponent("system/sysdata").path)
        print("version=\(state.systemVersion ?? "none") archives=\(archives.count) seconds=\((ContinuousClock.now - started).components.seconds)")
        #expect(state.systemVersion != nil)
        #expect(archives.contains("0100000000000802"))
    }
}
