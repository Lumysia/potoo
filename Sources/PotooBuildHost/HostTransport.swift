import Foundation
import PotooInterface

public protocol HostTransport: Sendable {
    func deliver(kind: String, payload: Data, files: [URL], to person: PersonRef) async throws(Reason)

    func publish(_ status: HostStatus) async throws(Reason)

    func offer(_ file: URL, sha256: Digest) async throws(Reason) -> Digest

    func recognizes(_ file: Digest) -> Bool
}

public struct HostLayout: Sendable {
    /// The builds folder.
    public let root: URL
    /// What the host knows of game files, in its home.
    public let library: URL

    public init(root: URL, home: URL) {
        self.root = root
        library = home.appending(path: "library", directoryHint: .isDirectory)
    }

    public var libraryDatabase: URL { library.appending(path: "library.sqlite") }
    public var images: ContentStore { ContentStore(folder: library.appending(path: "images")) }

    public var database: URL { root.appending(path: "host.sqlite") }
    public var sources: ContentStore { ContentStore(folder: root.appending(path: "sources")) }
    public var chunks: ContentStore { ContentStore(folder: root.appending(path: "chunks")) }
    public var snapshots: URL { root.appending(path: "snapshots") }
    public var staged: URL { root.appending(path: "staged") }

    public func job(_ id: BuildJobID) -> URL { root.appending(path: "jobs").appending(path: id.rawValue) }
    public func snapshot(named name: String) -> URL { snapshots.appending(path: name) }
}
