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

    /// Runs a command whose output only matters when it fails, writing both streams to `log`.
    public static func execute(_ program: String, _ arguments: [String], in folder: URL? = nil, path: String, log: URL) async throws(Reason) {
        let descriptor: FileDescriptor
        do {
            descriptor = try FileDescriptor.open(FilePath(log.path), .writeOnly, options: [.create, .truncate], permissions: [.ownerReadWrite, .groupRead, .otherRead])
        } catch {
            throw Reason.unexpected.with(["tool": program, "log": log.path, "error": String(describing: error)])
        }
        defer { try? descriptor.close() }
        do {
            let result = try await Subprocess.run(
                .path(FilePath(program)),
                arguments: Arguments(arguments),
                environment: .custom(["PATH": path, "HOME": NSHomeDirectory(), "LANG": "en_US.UTF-8"]),
                workingDirectory: folder.map { FilePath($0.path) },
                output: .fileDescriptor(descriptor, closeAfterSpawningProcess: false),
                error: .fileDescriptor(descriptor, closeAfterSpawningProcess: false)
            )
            guard case .exited(0) = result.terminationStatus else {
                throw Reason.unexpected.with(["tool": program, "status": "\(result.terminationStatus)", "log": log.path])
            }
        } catch let reason as Reason {
            throw reason
        } catch {
            throw Reason.unexpected.with(["tool": program, "error": String(describing: error)])
        }
    }
}
