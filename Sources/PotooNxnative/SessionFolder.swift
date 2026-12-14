import Foundation
import PotooInterface

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

struct SessionFacts: Codable, Hashable, Sendable {
    var session: SessionID
    var title: TitleID
    var gameBuild: GameBuildID
    var buildRequest: BuildRequestID
    var capture: CaptureID?
    var commitBase: Int
    var created: Date
}

struct ExitRecord: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        case exited
        case signalled
    }

    var kind: Kind
    var status: Int32
    var at: Date
}

struct SessionFolder: Sendable {
    let url: URL

    var facts: URL { url.appendingPathComponent("session.json") }
    var events: URL { url.appendingPathComponent("events.ndjson") }
    var heartbeat: URL { url.appendingPathComponent("heartbeat.json") }
    var exit: URL { url.appendingPathComponent("exit.json") }
    var alive: URL { url.appendingPathComponent("alive.lock") }
    var snapshots: URL { url.appendingPathComponent("snapshots", isDirectory: true) }
    var processID: URL { url.appendingPathComponent("process.json") }
    var friends: URL { url.appendingPathComponent("friends.tsv") }
    var picture: URL { url.appendingPathComponent("picture.jpg") }

    static func create(_ facts: SessionFacts, in sessions: URL) throws(Reason) -> SessionFolder {
        let folder = SessionFolder(url: sessions.appendingPathComponent(facts.session.rawValue, isDirectory: true))
        let staging = SessionFolder(url: sessions.appendingPathComponent(".\(facts.session.rawValue)", isDirectory: true))
        do {
            try FileManager.default.createDirectory(at: staging.url, withIntermediateDirectories: true)
            try JSONEncoder().encode(facts).write(to: staging.facts, options: .atomic)
            try Data().write(to: staging.events)
            try Data().write(to: staging.alive)
            try FileManager.default.moveItem(at: staging.url, to: folder.url)
        } catch {
            try? FileManager.default.removeItem(at: staging.url)
            throw Reason(error)
        }
        return folder
    }

    func write(picture data: Data?) throws(Reason) {
        guard let data else { return }
        do {
            try data.write(to: picture, options: .atomic)
        } catch {
            throw Reason(error)
        }
    }

    func readFacts() -> SessionFacts? {
        guard let data = try? Data(contentsOf: facts) else { return nil }
        return try? JSONDecoder().decode(SessionFacts.self, from: data)
    }

    func readLines() -> [SessionLine] {
        guard let data = try? Data(contentsOf: events) else { return [] }
        return SessionLine.complete(in: data).lines
    }

    func readExit() -> ExitRecord? {
        guard let data = try? Data(contentsOf: exit) else { return nil }
        return try? JSONDecoder().decode(ExitRecord.self, from: data)
    }

    func write(_ record: ExitRecord) {
        try? JSONEncoder().encode(record).write(to: exit, options: .atomic)
    }

    func history() -> SessionHistory? {
        readFacts().map { SessionHistory(readLines(), base: $0.commitBase) }
    }

    func readProcessID() -> Int32? {
        guard let data = try? Data(contentsOf: processID) else { return nil }
        return try? JSONDecoder().decode(Int32.self, from: data)
    }

    func write(processID pid: Int32) {
        try? JSONEncoder().encode(pid).write(to: processID, options: .atomic)
    }

    func readHeartbeat() -> Date? {
        guard let data = try? Data(contentsOf: heartbeat) else { return nil }
        return try? JSONDecoder().decode(Date.self, from: data)
    }

    func beat(_ at: Date) {
        try? JSONEncoder().encode(at).write(to: heartbeat, options: .atomic)
    }

    func holdAlive() throws(Reason) -> FileHandle {
        guard let handle = FileHandle(forUpdatingAtPath: alive.path) else { throw Reason.notFound.with(["file": "alive.lock"]) }
        guard flock(handle.fileDescriptor, LOCK_EX | LOCK_NB) == 0 else {
            try? handle.close()
            throw Reason.busy
        }
        return handle
    }

    var isAlive: Bool {
        let descriptor = open(alive.path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        if flock(descriptor, LOCK_EX | LOCK_NB) == 0 {
            flock(descriptor, LOCK_UN)
            return false
        }
        return errno == EWOULDBLOCK
    }
}
