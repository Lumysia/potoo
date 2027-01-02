import EngineReleases
import Foundation
import PotooBuildHost
import PotooInterface

extension Download {
    /// What is still missing of it beside what an earlier try left in `file`.
    func left(at file: URL) -> Int64? {
        let here = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.int64Value ?? 0
        return bytes.map { max($0 - here, 0) }
    }

    /// Goes on with what an earlier try left in `file`.
    public func fetch(to file: URL, environment: ToolEnvironment) async throws(Reason) {
        if FileManager.default.fileExists(atPath: file.path), try Digest.sha256(ofFile: file) == sha256 { return }
        let url = url
        try await NetworkStep(writes: [file], expecting: left(at: file)).persist { () async throws(Reason) in
            do throws(Reason) {
                _ = try await Tool.output("/usr/bin/curl", ["--fail", "--location", "--silent", "--show-error", "--connect-timeout", "30", "--speed-limit", "1000", "--speed-time", "60", "--continue-at", "-", "--output", file.path, url], environment: environment)
            } catch {
                if let status = error.details["status"], Self.refusals.contains(status) { try FileCloner.remove(file) }
                throw error
            }
        }
        guard try Digest.sha256(ofFile: file) == sha256 else {
            try FileCloner.remove(file)
            throw Reason.damagedFile.with(["file": URL(string: url)?.lastPathComponent ?? url])
        }
    }

    /// How curl ends when the server answers but doesn't give the rest of a file, so the next try has to start over.
    private static let refusals = ["exited(22)", "exited(33)"]
}
