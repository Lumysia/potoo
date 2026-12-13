import Foundation
import PotooInterface
import Subprocess
#if canImport(System)
import System
#else
import SystemPackage
#endif

/// Runs a short helper command in a clean environment and returns its standard output.
public enum Tool {
    /// `success` lists the exit codes that mean the tool did its job.
    public static func output(_ program: String, _ arguments: [String], in folder: URL? = nil, path: String, success: Set<Int32> = [0]) async throws(Reason) -> String {
        do {
            let result = try await run(
                .path(FilePath(program)),
                arguments: Arguments(arguments),
                environment: .custom(["PATH": path, "HOME": NSHomeDirectory(), "LANG": "en_US.UTF-8"]),
                workingDirectory: folder.map { FilePath($0.path) },
                output: .string(limit: 1 << 20),
                error: .string(limit: 1 << 16)
            )
            guard case .exited(let code) = result.terminationStatus, success.contains(code) else {
                throw Reason.unexpected.with(["tool": program, "status": "\(result.terminationStatus)", "error": result.standardError])
            }
            return result.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch let reason as Reason {
            throw reason
        } catch {
            throw Reason.unexpected.with(["tool": program, "error": String(describing: error)])
        }
    }
}
