#if os(iOS)
import Foundation
import PotooInterface
import PotooKeeping
import PotooPSP

/// The engine an app carries, as the reader of its own files.
package struct PSPEngineReader: PSPFileReader {
    private let binary: URL
    private let turns: PSPEngineTurns

    package init(_ framework: URL, turns: PSPEngineTurns) {
        binary = framework.appendingPathComponent("PPSSPP")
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
        try await turns.read { () async throws(Reason) in
            try await offThePool { [binary] () throws(Reason) in try work(try PPSSPPLibrary(binary)) }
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
