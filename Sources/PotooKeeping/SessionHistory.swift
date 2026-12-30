import Foundation
import PotooInterface

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

package struct SessionHistory: Sendable {
    package private(set) var started: Date?
    package private(set) var playable: Date?
    package private(set) var commits: [SaveCommit] = []
    package private(set) var snapshots: [SavePart: [Int: String]] = [:]
    package private(set) var end: SessionLine?
    package private(set) var latest: Date?
    package private(set) var unsnapshotted: [SessionLine] = []
    package let base: Int

    package init(_ lines: [SessionLine] = [], base: Int = 0) {
        self.base = base
        for line in lines { _ = take(line) }
    }

    package var lastCommitNumber: Int {
        max(commits.map(\.number).max() ?? base, unsnapshotted.compactMap(\.commitNumber).map { base + $0 }.max() ?? base)
    }

    /// The copies of commits whose hash never came.
    package var withoutHash: [String] { unsnapshotted.compactMap(copy) }

    private func copy(_ line: SessionLine) -> String? {
        guard let user = line.user, let number = line.commitNumber else { return nil }
        return "\(user)-\(number)"
    }

    package mutating func recover(in snapshots: URL, hash: (URL) -> String?) -> [SaveCommit] {
        var recovered: [SaveCommit] = []
        for line in unsnapshotted {
            guard let name = copy(line), let part = line.user.flatMap(SavePart.init(rawValue:)), let number = line.commitNumber else { continue }
            let folder = snapshots.appendingPathComponent(name, isDirectory: true)
            guard FileManager.default.fileExists(atPath: folder.path), let digest = hash(SaveCopy.save(in: folder)), !digest.isEmpty else { continue }
            let commit = SaveCommit(part: part, number: base + number, digest: Digest(digest), at: line.time)
            commits.append(commit)
            self.snapshots[part, default: [:]][commit.number] = name
            recovered.append(commit)
        }
        unsnapshotted = []
        return recovered
    }

    package mutating func take(_ line: SessionLine) -> EngineEvent? {
        latest = max(latest ?? line.time, line.time)
        switch line.event {
        case .start where started == nil:
            started = line.time
            return .started(line.time)
        case .frame where playable == nil:
            playable = line.time
            return .playable(line.time)
        case .commit:
            unsnapshotted.append(line)
            return nil
        case .snapshot:
            unsnapshotted.removeAll { $0.user == line.user && $0.commitNumber == line.commitNumber }
            guard let commit = commit(line), let folder = line.snapshot else { return nil }
            commits.append(commit)
            snapshots[commit.part, default: [:]][commit.number] = folder
            return .saveCommitted(commit)
        case .end where end == nil:
            end = line
            return nil
        default:
            return nil
        }
    }

    package func outcome(exit: ExitRecord?) -> SessionOutcome? {
        if let end { return Self.outcome(end, playable: playable != nil) }
        guard let exit else { return nil }
        return Self.outcome(exit, playable: playable != nil)
    }

    package func ended(exit: ExitRecord?) -> Date? {
        end?.time ?? exit?.at
    }

    package func evidence(_ facts: SessionFacts, heartbeat: Date?, exit: ExitRecord?) -> SessionEvidence {
        let started = started ?? facts.created
        let last = [started, latest, heartbeat, exit?.at].compactMap { $0 }.max() ?? started
        return SessionEvidence(session: facts.session, title: facts.title, gameBuild: facts.gameBuild, buildRequest: facts.buildRequest, started: started, playable: playable, lastEvidence: last, ended: ended(exit: exit), outcome: outcome(exit: exit), commits: commits)
    }

    private func commit(_ line: SessionLine) -> SaveCommit? {
        guard let user = line.user, let part = SavePart(rawValue: user), let number = line.commitNumber, let hash = line.hash, !hash.isEmpty else { return nil }
        return SaveCommit(part: part, number: base + number, digest: Digest(hash), at: line.time)
    }

    private static func outcome(_ end: SessionLine, playable: Bool) -> SessionOutcome {
        var details = ["outcome": end.outcome ?? "unknown"]
        if let signal = end.signal { details["signal"] = String(signal) }
        if let code = end.exitCode { details["exit-code"] = String(code) }
        switch end.outcome {
        case "quit":
            return .exited
        case "crash" where playable:
            return .crashed(Reason.unexpected.with(details))
        case "gpu_lost" where playable:
            return .gpuReclaimed
        case SessionLine.modRefused:
            return .launchFailed(Reason.modDoesNotFit)
        default:
            return .launchFailed(Reason.launchFailed.with(details))
        }
    }

    private static let gpuLostStatus: Int32 = 70
    private static let signalBase: Int32 = 128

    private static func outcome(_ exit: ExitRecord, playable: Bool) -> SessionOutcome {
        let signal: Int32? = switch exit.kind {
        case .signalled: exit.status
        case .exited where exit.status > signalBase: exit.status - signalBase
        case .exited: nil
        }
        if signal == SIGKILL { return .killed }
        if exit.kind == .exited, exit.status == 0 { return .exited }
        if exit.kind == .exited, exit.status == gpuLostStatus, playable { return .gpuReclaimed }
        let details = signal.map { ["signal": String($0)] } ?? ["exit-code": String(exit.status)]
        return playable ? .crashed(Reason.unexpected.with(details)) : .launchFailed(Reason.launchFailed.with(details))
    }
}
