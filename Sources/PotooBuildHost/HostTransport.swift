import Foundation
import PotooInterface

/// How a host's messages and status leave it. The real one is Burrow; the command line prints them.
public protocol HostTransport: Sendable {
    /// Hands over one message; `id` is stable, so a receiver drops a repeat.
    func deliver(id: String, kind: String, payload: Data, to person: PersonID) async throws(Reason)

    func publish(_ status: HostStatus) async throws(Reason)
}

/// What this host offers, as its status says.
public struct HostOffer: Sendable {
    public var engine: EngineID
    public var engineCommit: String
    public var targets: [BuildTarget]

    public init(engine: EngineID, engineCommit: String, targets: [BuildTarget]) {
        self.engine = engine
        self.engineCommit = engineCommit
        self.targets = targets
    }
}

/// Where a host keeps everything under its root folder.
public struct HostLayout: Sendable {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    public var database: URL { root.appending(path: "host.sqlite") }
    public var sources: ContentStore { ContentStore(folder: root.appending(path: "sources")) }
    public var chunks: ContentStore { ContentStore(folder: root.appending(path: "chunks")) }
    public var snapshots: URL { root.appending(path: "snapshots") }
    public var staged: URL { root.appending(path: "staged") }

    public func job(_ id: BuildJobID) -> URL { root.appending(path: "jobs").appending(path: id.rawValue) }
    public func snapshot(named name: String) -> URL { snapshots.appending(path: name) }
}
