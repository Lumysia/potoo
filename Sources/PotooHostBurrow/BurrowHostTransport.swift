import BurrowCore
import Foundation
import PotooBuildHost
import PotooBurrow
import PotooInterface

public struct BurrowHostTransport: HostTransport {
    private static let chunkRoot = "chunks"
    private static let imageRoot = "images"

    /// The folders files are offered from, by the names Burrow keeps for them.
    public static func fileRoots(_ layout: HostLayout) -> [String: URL] {
        [chunkRoot: layout.chunks.folder, imageRoot: layout.images.folder]
    }

    let burrow: Burrow
    let roots: [String: URL]

    public init(burrow: Burrow, layout: HostLayout) {
        self.burrow = burrow
        roots = Self.fileRoots(layout)
    }

    public func deliver(kind: String, payload: Data, files: [URL], to person: PersonRef) async throws(Reason) {
        guard let friend = PersonID(person), let type = DataKinds.kind(named: kind) else {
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
        let path = file.standardizedFileURL.path
        for (name, folder) in roots {
            let folder = folder.standardizedFileURL.path, root = folder.hasSuffix("/") ? folder : folder + "/"
            if path.hasPrefix(root) { return FileLocation(root: name, path: String(path.dropFirst(root.count))) }
        }
        throw Reason.notFound.with(["file": file.lastPathComponent])
    }
}
