#if os(macOS) || os(Linux)
import Foundation
import PotooInterface
import PotooNxnative

/// The keeper as a program of its own, so a game's saves reach the store and the cloud while Potoo is closed.
package struct KeeperProgram: SessionKeeper {
    package struct Arguments: Sendable {
        package var engine: EngineID
        package var folder: SessionFolder
        package var places: NxnativePlaces

        init(engine: EngineID, folder: SessionFolder, places: NxnativePlaces) {
            self.engine = engine
            self.folder = folder
            self.places = places
        }

        package init?(_ words: [String]) {
            guard words.count == 4 else { return nil }
            let folders = words.dropFirst().map { URL(fileURLWithPath: $0, isDirectory: true) }
            self.init(engine: EngineID(words[0]), folder: SessionFolder(url: folders[0]), places: NxnativePlaces(root: folders[1], caches: folders[2]))
        }

        var words: [String] { [engine.rawValue, folder.url.path, places.root.path, places.caches.path] }
    }

    /// What the program says on its output once the game runs, or why it doesn't.
    package struct Answer: Codable, Sendable {
        package var refused: Reason?

        package init(refused: Reason?) {
            self.refused = refused
        }

        package var line: Data { ((try? JSONEncoder().encode(self)) ?? Data()) + Data("\n".utf8) }
    }

    private let program: URL
    private let places: NxnativePlaces

    package init(_ program: URL, places: NxnativePlaces) {
        self.program = program
        self.places = places
    }

    package func start(_ folder: SessionFolder, of engine: EngineID, held: FileHandle) async throws(Reason) {
        guard FileManager.default.isExecutableFile(atPath: program.path) else { throw Reason.notInstalled.with(["missing": program.lastPathComponent]) }
        let process = Process(), answers = Pipe()
        process.executableURL = program
        process.arguments = Arguments(engine: engine, folder: folder, places: places).words
        process.standardInput = held
        process.standardOutput = answers
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw Reason.launchFailed.with(["phase": "keeper", "error": GameProcess.cause(of: error)])
        }
        let reading = answers.fileHandleForReading
        let answer = try await offThePool { () throws(Reason) in Self.answer(from: reading) }
        guard let answer else { throw Reason.launchFailed.with(["phase": "keeper"]) }
        if let refused = answer.refused { throw refused }
    }

    private static func answer(from reading: FileHandle) -> Answer? {
        var data = Data()
        while !data.contains(UInt8(ascii: "\n")) {
            let more = reading.availableData
            guard !more.isEmpty else { return nil }
            data += more
        }
        return try? JSONDecoder().decode(Answer.self, from: data)
    }
}
#endif
