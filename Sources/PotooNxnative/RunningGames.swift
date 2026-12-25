import Foundation
import PotooInterface

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

extension NxnativeRuntime {
    public func runningSessions() async -> [RunningSession] {
        sessionFolders().compactMap { folder -> RunningSession? in
            guard let facts = folder.readFacts() else { return nil }
            if let entry = running[facts.session] {
                return RunningSession(evidence: entry.session.history.evidence(facts, heartbeat: folder.readHeartbeat(), exit: nil), session: entry.session)
            }
            return folder.isAlive ? adopt(folder, facts: facts) : nil
        }
    }

    private func adopt(_ folder: SessionFolder, facts: SessionFacts) -> RunningSession {
        let session = NxnativeSession(id: facts.session, base: facts.commitBase)
        session.attach(AdoptedGame(pid: folder.readProcessID(), control: Self.controlSocket(of: facts.session)))
        let tail = follow(session, in: folder, endsWithEndLine: false)
        tail.drain()
        running[facts.session] = Running(session: session, folder: folder, tail: tail, heartbeat: heartbeat(folder), title: facts.title)
        AliveLock(file: folder.alive).released { [weak self] in
            Task { await self?.finish(facts.session, exit: nil) }
        }
        let evidence = session.history.evidence(facts, heartbeat: folder.readHeartbeat(), exit: nil)
        return RunningSession(evidence: evidence, session: session)
    }
}

struct AdoptedGame: GameControl {
    let pid: Int32?
    var control: (@Sendable (String, Duration) async -> String?)?

    func command(_ line: String, patience: Duration) async -> String? {
        await control?(line, patience)
    }

    var processID: Int32? { pid }

    func stop() {
        if let pid { kill(pid, SIGTERM) }
    }
}
