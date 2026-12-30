#if os(iOS)
import Foundation
import PotooInterface
import PotooKeeping
import PotooPSP

/// The engine as the reader of its own files.
package struct PSPEngineReader: PSPFileReader {
    private let shared: any PSPSharedEngine
    private let turns: PSPEngineTurns

    package init(_ shared: any PSPSharedEngine, turns: PSPEngineTurns) {
        self.shared = shared
        self.turns = turns
    }

    package func read(_ file: URL, art: URL) async throws(Reason) -> PSPFile {
        try PSPFile(said: try await use { engine throws(Reason) in
            try create(art)
            return engine.read(file, art: art)
        })
    }

    package func unpack(_ file: URL, to folder: URL) async throws(Reason) {
        try await use { engine throws(Reason) in
            try create(folder)
            guard engine.unpack(file, to: folder) else { throw Reason.damagedFile.with(["file": file.lastPathComponent]) }
        }
    }

    private func use<T: Sendable>(_ work: @escaping @Sendable (PPSSPPLibrary) throws(Reason) -> T) async throws(Reason) -> T {
        let framework = try await shared.ready()
        return try await turns.read { () async throws(Reason) in
            try await offThePool { () throws(Reason) in try work(try PPSSPPLibrary(framework.appendingPathComponent("PPSSPP"))) }
        }
    }
}

private func create(_ folder: URL) throws(Reason) {
    do {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    } catch {
        throw Reason(error)
    }
}
#endif
