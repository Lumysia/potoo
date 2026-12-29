import Foundation
import PotooBuildHost
import PotooInterface

/// A library an engine loads that nobody publishes the way the engine needs it: compiled from its
/// released source, with every function visible, by the Xcode that compiles the engine's games.
public struct CompiledLibrary: Codable, Hashable, Sendable {
    public var name: String
    public var source: FetchedTool
    public var folders: [String]
    public var flags: [String]

    public init(name: String, source: FetchedTool, folders: [String], flags: [String] = []) {
        self.name = name
        self.source = source
        self.folders = folders
        self.flags = flags
    }

    public func folder(in tools: URL) -> URL {
        source.folder(in: tools).appending(path: "made-\(Digest.sha256(of: Data((folders + flags).joined(separator: "\n").utf8)).rawValue.suffix(12))", directoryHint: .isDirectory)
    }

    public func compile(in tools: URL, with compiler: [String], environment: ToolEnvironment) async throws(Reason) {
        let folder = folder(in: tools), library = folder.appending(path: "\(name).dylib"), making = folder.appending(path: "\(UUID().uuidString).dylib")
        guard !FileManager.default.fileExists(atPath: library.path) else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, reason: "engine-tools")
        let root = source.folder(in: tools)
        var files: [String] = []
        for sources in folders.map({ root.appending(path: $0) }) {
            let found = (try? FileManager.default.contentsOfDirectory(atPath: sources.path)) ?? []
            files += found.filter { $0.hasSuffix(".c") }.sorted().map { sources.appending(path: $0).path }
        }
        _ = try await Tool.output(compiler[0], compiler.dropFirst() + ["-O2", "-fPIC", "-shared"] + flags + ["-o", making.path] + files, environment: environment)
        try FileCloner.move(making, to: library)
    }
}
