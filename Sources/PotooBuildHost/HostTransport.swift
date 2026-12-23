import Foundation
import PotooInterface

public protocol HostTransport: Sendable {
    func deliver(kind: String, payload: Data, files: [URL], to person: PersonRef) async throws(Reason)

    func publish(_ status: HostStatus) async throws(Reason)

    func offer(_ file: URL, sha256: Digest) async throws(Reason) -> Digest

    /// A build stored under another transport is built again rather than sent with ids devices
    /// can't fetch.
    func recognizes(_ file: Digest) -> Bool
}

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
