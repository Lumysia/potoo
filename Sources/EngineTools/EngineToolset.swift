import Foundation
import PotooBuildHost
import PotooInterface

/// The Python and the programs one version of an engine works with. Their folders are named by what
/// is in them, so versions that need the same share them and a new one never changes another's.
public struct EngineToolset: Hashable, Sendable {
    public var python: PythonEnvironment
    public var programs: EnginePrograms?

    public init(python: PythonEnvironment, programs: EnginePrograms? = nil) {
        self.python = python
        self.programs = programs
    }

    public var isReady: Bool { python.isReady && programs?.isReady != false }

    var left: Int64? { [python.left, programs.map(\.left) ?? 0].sum }

    func prepare(_ environment: ToolEnvironment) async throws(Reason) {
        try await programs?.prepare(environment)
        try await python.prepare(path: environment.path)
    }

    static func mark(_ contents: [String]) -> String {
        String(Digest.sha256(of: Data(contents.joined(separator: "\n").utf8)).rawValue.suffix(12))
    }

    private static func whole(_ folder: URL) -> URL { folder.appending(path: ".whole") }

    static func isWhole(_ folder: URL) -> Bool { FileManager.default.fileExists(atPath: whole(folder).path) }

    static func markWhole(_ folder: URL) throws(Reason) {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data().write(to: whole(folder))
        } catch {
            throw Reason(error)
        }
    }
}

extension Sequence<Int64?> {
    /// Nil when one of them isn't known.
    var sum: Int64? {
        reduce(0) { sum, next in sum.flatMap { sum in next.map { sum + $0 } } }
    }
}
