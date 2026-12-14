import BurrowCore
import Foundation
import PotooBuildHost
import PotooBurrow
import PotooInterface

/// A build host's messages, status and chunks through Burrow: each message goes to the person's
/// pair conversation with the chunk files it names attached, status is the host's short-lived
/// state, and chunks are offered in place from the host's chunk store.
public struct BurrowHostTransport: HostTransport {
    /// The Burrow file root the host's chunk store is registered under.
    public static let chunkRoot = "chunks"

    let burrow: Burrow
    let chunks: URL

    public init(burrow: Burrow, chunks: URL) {
        self.burrow = burrow
        self.chunks = chunks.standardizedFileURL
    }

    public func deliver(id: String, kind: String, payload: Data, files: [URL], to person: PotooInterface.PersonID) async throws(Reason) {
        guard let friend = BurrowCore.PersonID(person.rawValue), let type = DataKinds.kind(named: kind) else {
            throw Reason.malformed.with(["kind": kind])
        }
        var attachments: [AttachmentDraft] = []
        for file in files.prefix(Limits.attachments) {
            attachments.append(AttachmentDraft(source: .inPlace(try location(of: file)), name: file.lastPathComponent, mediaType: "application/octet-stream"))
        }
        let content = MessageContent.app(AppPayload(kind: KindName(kind), version: type.descriptor.version, bytes: payload))
        do {
            _ = try await burrow.conversations.send(Draft(content, attachments: attachments), to: .pair(friend))
        } catch {
            throw Reason(burrow: error)
        }
    }

    public func publish(_ status: HostStatus) async throws(Reason) {
        do {
            try await burrow.data.publish(status, as: StatusKind(HostStatus.self))
        } catch {
            throw Reason(burrow: error)
        }
    }

    public func offer(_ file: URL, sha256: Digest) async throws(Reason) -> Digest {
        let location = try location(of: file)
        do {
            return Digest(try await burrow.files.add(.inPlace(location), readers: .messageReaders).id.description)
        } catch {
            throw Reason(burrow: error)
        }
    }

    public func recognizes(_ file: Digest) -> Bool {
        FileID(file.rawValue) != nil
    }

    func location(of file: URL) throws(Reason) -> FileLocation {
        let root = chunks.path.hasSuffix("/") ? chunks.path : chunks.path + "/"
        let path = file.standardizedFileURL.path
        guard path.hasPrefix(root) else { throw Reason.notFound.with(["file": file.lastPathComponent]) }
        return FileLocation(root: Self.chunkRoot, path: String(path.dropFirst(root.count)))
    }
}
