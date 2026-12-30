import Foundation
import PotooInterface

package struct SessionFacts: Codable, Hashable, Sendable {
    package var session: SessionID
    package var title: TitleID
    package var gameBuild: GameBuildID
    package var buildRequest: BuildRequestID
    package var commitBase: Int
    package var created: Date

    package init(session: SessionID, title: TitleID, gameBuild: GameBuildID, buildRequest: BuildRequestID, commitBase: Int, created: Date) {
        self.session = session
        self.title = title
        self.gameBuild = gameBuild
        self.buildRequest = buildRequest
        self.commitBase = commitBase
        self.created = created
    }
}

package struct ExitRecord: Codable, Hashable, Sendable {
    package enum Kind: String, Codable, Sendable {
        case exited
        case signalled
    }

    package var kind: Kind
    package var status: Int32
    package var at: Date

    package init(kind: Kind, status: Int32, at: Date) {
        self.kind = kind
        self.status = status
        self.at = at
    }
}

package struct SessionFolder: Sendable {
    package let url: URL

    package init(url: URL) {
        self.url = url
    }

    package var facts: URL { url.appendingPathComponent("session.json") }
    package var events: URL { url.appendingPathComponent("events.ndjson") }
    package var heartbeat: URL { url.appendingPathComponent("heartbeat.json") }
    package var exit: URL { url.appendingPathComponent("exit.json") }
    package var alive: URL { url.appendingPathComponent("alive.lock") }
    /// Held by the program that looks after the game's saves, until the last of them is kept.
    package var keeper: URL { url.appendingPathComponent("keeper.lock") }
    package var snapshots: URL { url.appendingPathComponent("snapshots", isDirectory: true) }
    package var processID: URL { url.appendingPathComponent("process.json") }
    package var friends: URL { url.appendingPathComponent("friends.tsv") }
    package var picture: URL { url.appendingPathComponent("picture.jpg") }

    package static func all(in sessions: URL) -> [SessionFolder] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: sessions.path)) ?? []
        return names.filter { !$0.hasPrefix(".") }.sorted().map { SessionFolder(url: sessions.appendingPathComponent($0, isDirectory: true)) }
    }

    package static func create(_ facts: SessionFacts, in sessions: URL) throws(Reason) -> SessionFolder {
        let folder = SessionFolder(url: sessions.appendingPathComponent(facts.session.rawValue, isDirectory: true))
        let staging = SessionFolder(url: sessions.appendingPathComponent(".\(facts.session.rawValue)", isDirectory: true))
        do {
            try FileManager.default.createDirectory(at: staging.url, withIntermediateDirectories: true)
            try JSONEncoder().encode(facts).write(to: staging.facts, options: .atomic)
            try Data().write(to: staging.events)
            try Data().write(to: staging.alive)
            try Data().write(to: staging.keeper)
            try FileManager.default.moveItem(at: staging.url, to: folder.url)
        } catch {
            try? FileManager.default.removeItem(at: staging.url)
            throw Reason(error)
        }
        return folder
    }

    package func write(picture data: Data?) throws(Reason) {
        guard let data else { return }
        do {
            try data.write(to: picture, options: .atomic)
        } catch {
            throw Reason(error)
        }
    }

    package func readFacts() -> SessionFacts? {
        guard let data = try? Data(contentsOf: facts) else { return nil }
        return try? JSONDecoder().decode(SessionFacts.self, from: data)
    }

    package func readLines() -> [SessionLine] {
        guard let data = try? Data(contentsOf: events) else { return [] }
        return SessionLine.complete(in: data).lines
    }

    package func append(_ line: SessionLine) {
        guard let data = try? JSONEncoder().encode(line), let file = try? FileHandle(forWritingTo: events) else { return }
        defer { try? file.close() }
        guard (try? file.seekToEnd()) != nil else { return }
        try? file.write(contentsOf: data + Data("\n".utf8))
    }

    package func readExit() -> ExitRecord? {
        guard let data = try? Data(contentsOf: exit) else { return nil }
        return try? JSONDecoder().decode(ExitRecord.self, from: data)
    }

    package func write(_ record: ExitRecord) {
        try? JSONEncoder().encode(record).write(to: exit, options: .atomic)
    }

    package func history() -> SessionHistory? {
        readFacts().map { SessionHistory(readLines(), base: $0.commitBase) }
    }

    package func readProcessID() -> Int32? {
        guard let data = try? Data(contentsOf: processID) else { return nil }
        return try? JSONDecoder().decode(Int32.self, from: data)
    }

    package func write(processID pid: Int32) {
        try? JSONEncoder().encode(pid).write(to: processID, options: .atomic)
    }

    package func readHeartbeat() -> Date? {
        guard let data = try? Data(contentsOf: heartbeat) else { return nil }
        return try? JSONDecoder().decode(Date.self, from: data)
    }

    package func beat(_ at: Date) {
        try? JSONEncoder().encode(at).write(to: heartbeat, options: .atomic)
    }

    package var isAlive: Bool { AliveLock(file: alive).isHeld || AliveLock(file: keeper).isHeld }

    /// Called with the time the game was gone, once nobody looks after its saves any more.
    package func ended(_ then: @escaping @Sendable (Date) -> Void) {
        let keeper = AliveLock(file: keeper)
        AliveLock(file: alive).released {
            let gone = Date()
            keeper.released { then(gone) }
        }
    }
}
