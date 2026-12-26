import Foundation
import PotooBuildHost
import PotooInterface

public struct EngineSource: Codable, Hashable, Sendable {
    public var origin: String
    public var python: PythonEnvironment
    public var programs: [String: String]

    public init(origin: String, python: PythonEnvironment, programs: [String: String] = [:]) {
        self.origin = origin
        self.python = python
        self.programs = programs
    }

    func prepare(_ repository: URL, environment: ToolEnvironment) async throws(Reason) {
        let folders = environment.path.split(separator: ":")
        let missing = programs.filter { program, _ in !folders.contains { FileManager.default.isExecutableFile(atPath: "\($0)/\(program)") } }
        guard missing.isEmpty else { throw Reason.engineProgramsMissing.with(["formulas": Set(missing.values).sorted().joined(separator: " ")]) }
        try await python.prepare(path: environment.path)
        guard !FileManager.default.fileExists(atPath: repository.path) else { return }
        let cloning = repository.deletingLastPathComponent().appending(path: "\(repository.lastPathComponent).cloning", directoryHint: .isDirectory)
        try FileCloner.remove(cloning)
        try FileManager.default.createDirectory(at: repository.deletingLastPathComponent(), withIntermediateDirectories: true, reason: "engine")
        _ = try await Tool.output("/usr/bin/git", EngineCheckouts.givingUpOnASilentServer + ["clone", "--quiet", "--no-checkout", "--filter=blob:none", "--origin", "origin", origin, cloning.path], environment: environment)
        try FileCloner.move(cloning, to: repository)
    }
}
