import Foundation
import PotooInterface

/// How a host's messages and status leave it. The real one is Burrow; the command line prints them.
public protocol HostTransport: Sendable {
    /// Hands over one message. A host stopped right after it hands the message over again, so
    /// receivers go by the request the message names. `files` are the stored chunk files it names,
    /// which travel with it.
    func deliver(kind: String, payload: Data, files: [URL], to person: PersonID) async throws(Reason)

    func publish(_ status: HostStatus) async throws(Reason)

    /// Offers a stored chunk file, which never changes, to the people who read the messages
    /// naming it, and returns the id devices fetch it by: the transport's own file id.
    /// `sha256` is the file's digest as the host stored it.
    func offer(_ file: URL, sha256: Digest) async throws(Reason) -> Digest

    /// Whether `file` is an id this transport gives out, so a build stored under another
    /// transport is built again rather than sent with ids devices can't fetch.
    func recognizes(_ file: Digest) -> Bool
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
