import Foundation
import PotooInterface
import PotooKeeping

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

extension NxnativeRuntime {
    public func runningSessions() async -> [RunningSession] {
        SessionFolder.all(in: places.sessions).compactMap { folder -> RunningSession? in
            guard let facts = folder.readFacts() else { return nil }
            if let entry = running[facts.session] {
                return RunningSession(evidence: entry.session.history.evidence(facts, heartbeat: folder.readHeartbeat(), exit: nil), session: entry.session)
            }
            return folder.isAlive ? adopt(folder, facts: facts) : nil
        }
    }

    private func adopt(_ folder: SessionFolder, facts: SessionFacts) -> RunningSession {
        let session = NxnativeSession(id: facts.session, base: facts.commitBase)
        session.attach(AdoptedGame(pid: folder.readProcessID(), control: ControlSocket(session: facts.session)))
        let tail = follow(session, in: folder, endsWithEndLine: false)
        tail.drain()
        running[facts.session] = Running(session: session, folder: folder, tail: tail, title: facts.title)
        folder.ended { [weak self] _ in
            Task { await self?.finish(facts.session) }
        }
        let evidence = session.history.evidence(facts, heartbeat: folder.readHeartbeat(), exit: nil)
        return RunningSession(evidence: evidence, session: session)
    }
}

struct AdoptedGame: GameControl {
    let pid: Int32?
    private let control: ControlSocket?
    private let told: KeptControl?
    private let capture = GameCapture()

    init(pid: Int32?, control: ControlSocket? = nil) {
        self.pid = pid
        self.control = control
        told = control.map { KeptControl(path: $0.path) }
    }

    func command(_ line: String, patience: Duration) async -> String? {
        await control?.ask(line, patience: patience)
    }

    func tell(_ line: String) async -> String? { await told?.ask(line) }

    var processID: Int32? { pid }

    func checkSharing() async throws(Reason) { try await capture.check(pid) }

    func share(with tap: (any GameTap)?, at size: GamePictureSize) async throws(Reason) {
        try await capture.share(pid, with: tap, at: size)
    }

    func stop() {
        if let pid { kill(pid, SIGTERM) }
    }
}
