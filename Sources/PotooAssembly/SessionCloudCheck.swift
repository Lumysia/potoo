#if os(macOS)
import Foundation
import PotooICloud
import PotooInterface
import PotooSessionProgram

/// Asks once whether the program that will look after a game's saves can write to iCloud after Potoo quit.
enum SessionCloudCheck {
    nonisolated static func start(root: URL, container: String?) async {
        let report = Assembly.caches(root: root).appendingPathComponent("logs/session-cloud-check.json")
        guard !FileManager.default.fileExists(atPath: report.path), let folder = await ICloudSaveCloud.documents(in: container) else { return }
        let process = Process()
        process.executableURL = Bundle.main.bundleURL.appending(path: "Contents/MacOS/potoo-session")
        process.arguments = [CloudCheck.command, folder.path, report.path]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            Log("session-program").note("check=waiting pid=\(process.processIdentifier)")
        } catch {
            Log("session-program").problem("check=not-started error=\(error)")
        }
    }
}
#endif
