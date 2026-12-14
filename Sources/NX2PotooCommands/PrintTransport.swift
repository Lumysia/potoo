import Foundation
import PotooBuildHost
import PotooInterface

/// Prints what a host sends: each message as one JSON line on standard output, status as a
/// short line on standard error.
struct PrintTransport: HostTransport {
    let started = ContinuousClock.now

    func deliver(id: String, kind: String, payload: Data, files: [URL], to person: PersonID) async throws(Reason) {
        let message = String(decoding: payload, as: UTF8.self)
        FileHandle.standardError.write(Data("\(kind) after \(Int((ContinuousClock.now - started).seconds)) s\n".utf8))
        print("{\"id\":\"\(id)\",\"kind\":\"\(kind)\",\"to\":\"\(person.rawValue)\",\"message\":\(message)}")
    }

    func offer(_ file: URL, sha256: Digest) async throws(Reason) -> Digest {
        sha256
    }

    func recognizes(_ file: Digest) -> Bool { true }

    func publish(_ status: HostStatus) async throws(Reason) {
        guard let job = status.jobs.first else { return }
        let work = job.progress.map { progress in progress.total.map { " \(progress.done)/\($0)" } ?? " \(progress.done)" } ?? ""
        FileHandle.standardError.write(Data("[\(job.stepIndex + 1)/\(job.stepCount)] \(job.step.name)\(work) \(Int(job.elapsed.components.seconds)) s\n".utf8))
    }
}
