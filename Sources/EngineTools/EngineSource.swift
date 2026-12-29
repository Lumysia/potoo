import Foundation
import PotooBuildHost
import PotooInterface

public struct EngineSource: Codable, Hashable, Sendable {
    public var origin: String
    public var python: PythonEnvironment
    public var programs: EnginePrograms?

    public init(origin: String, python: PythonEnvironment, programs: EnginePrograms? = nil) {
        self.origin = origin
        self.python = python
        self.programs = programs
    }

    var isReady: Bool { python.isReady && programs?.isReady != false }

    func prepare(_ repository: URL, environment: ToolEnvironment) async throws(Reason) {
        try await programs?.prepare(environment)
        try await python.prepare(path: environment.path)
        guard !FileManager.default.fileExists(atPath: repository.path) else { return }
        let cloning = repository.deletingLastPathComponent().appending(path: "\(repository.lastPathComponent).cloning", directoryHint: .isDirectory)
        try FileCloner.remove(cloning)
        try FileManager.default.createDirectory(at: repository.deletingLastPathComponent(), withIntermediateDirectories: true, reason: "engine")
        _ = try await Tool.output("/usr/bin/git", EngineCheckouts.givingUpOnASilentServer + ["clone", "--quiet", "--no-checkout", "--filter=blob:none", "--origin", "origin", origin, cloning.path], environment: environment)
        try FileCloner.move(cloning, to: repository)
    }
}
