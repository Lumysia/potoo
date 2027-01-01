import Foundation
import PotooInterface
import Subprocess
#if canImport(System)
import System
#else
import SystemPackage
#endif

public struct ToolEnvironment: Hashable, Sendable {
    public var path: String
    public var variables: [String: String]

    public init(path: String, variables: [String: String] = [:]) {
        self.path = path
        self.variables = variables
    }

    public var all: [String: String] {
        ["PATH": path, "HOME": NSHomeDirectory(), "LANG": "en_US.UTF-8"].merging(variables) { $1 }
    }
}

public enum Tool {
    private static var endingGently: PlatformOptions {
        var options = PlatformOptions()
        options.teardownSequence = [.gracefulShutDown(allowedDurationToNextStep: .seconds(5))]
        return options
    }

    public static func output(_ program: String, _ arguments: [String], in folder: URL? = nil, environment: ToolEnvironment, success: Set<Int32> = [0], limit: Int = 1 << 20) async throws(Reason) -> String {
        do {
            let result = try await run(
                .path(FilePath(program)),
                arguments: Arguments(arguments),
                environment: .custom(Dictionary(uniqueKeysWithValues: environment.all.map { (Environment.Key(rawValue: $0.key)!, $0.value) })),
                workingDirectory: folder.map { FilePath($0.path) },
                platformOptions: endingGently,
                output: .string(limit: limit),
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

    public static func execute(_ program: String, _ arguments: [String], in folder: URL? = nil, environment: ToolEnvironment, log: URL) async throws(Reason) {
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
                environment: .custom(Dictionary(uniqueKeysWithValues: environment.all.map { (Environment.Key(rawValue: $0.key)!, $0.value) })),
                workingDirectory: folder.map { FilePath($0.path) },
                platformOptions: endingGently,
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
