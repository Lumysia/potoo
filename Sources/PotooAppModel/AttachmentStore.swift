import BurrowCore
import Foundation
import Observation
import PotooInterface

@MainActor
@Observable
public final class AttachmentStore {
    public enum State: Equatable, Sendable {
        case idle
        case fetching(fraction: Double?)
        case waiting
        case ready(URL)
        case failed(BurrowError)
    }

    nonisolated static let keptDays: TimeInterval = 32
    nonisolated private static let checkEvery: Duration = .milliseconds(200)

    private let files: any Files
    private let folder: URL
    private let senderPatience: Duration
    private var states: [FileID: State] = [:]

    public init(files: any Files, folder: URL, senderPatience: Duration = .seconds(10)) {
        self.senderPatience = senderPatience
        self.files = files
        self.folder = folder
        Self.prune(folder: folder, olderThan: Date().addingTimeInterval(-Self.keptDays * 86_400))
    }

    public func state(of attachment: Attachment) -> State {
        state(of: attachment.file, named: attachment.name)
    }

    public func load(_ attachment: Attachment) {
        load(attachment.file, named: attachment.name)
    }

    public func location(of attachment: Attachment) -> URL {
        location(of: attachment.file, named: attachment.name)
    }

    public func originalState(of attachment: Attachment) -> State? {
        attachment.original.map { state(of: $0.file, named: $0.name) }
    }

    public func loadOriginal(_ attachment: Attachment) {
        if let original = attachment.original { load(original.file, named: original.name) }
    }

    public func bestFile(of attachment: Attachment) -> URL? {
        if case .ready(let original) = originalState(of: attachment) { return original }
        if case .ready(let shown) = state(of: attachment) { return shown }
        return nil
    }

    /// Copies of the attachments with every file they have, originals too, fetching what isn't
    /// here. When a sender stays out of reach it fails and the fetch goes on, so a later try
    /// finds more of them.
    func drafts(of attachments: [Attachment]) async throws(BurrowError) -> [AttachmentDraft] {
        for attachment in attachments {
            load(attachment)
            loadOriginal(attachment)
        }
        var drafts: [AttachmentDraft] = []
        for attachment in attachments {
            var draft = AttachmentDraft(source: .copy(try await arrived(attachment.file, named: attachment.name)), name: attachment.name, mediaType: attachment.mediaType, thumbnail: attachment.thumbnail)
            if let original = attachment.original {
                draft.original = AttachmentDraft.Original(source: .copy(try await arrived(original.file, named: original.name)), name: original.name, mediaType: original.mediaType)
            }
            drafts.append(draft)
        }
        return drafts
    }

    private func arrived(_ file: FileRef, named name: String) async throws(BurrowError) -> URL {
        var waited: Duration = .zero
        while true {
            switch state(of: file, named: name) {
            case .ready(let url): return url
            case .failed(.notFound): throw .unreachable
            case .failed(let error): throw error
            case .waiting where waited >= senderPatience: throw .unreachable
            case .waiting: waited += Self.checkEvery
            case .idle, .fetching: waited = .zero
            }
            guard (try? await Task.sleep(for: Self.checkEvery)) != nil else { throw .closed }
        }
    }

    private func state(of file: FileRef, named name: String) -> State {
        if let known = states[file.id] { return known }
        let url = location(of: file, named: name)
        return FileManager.default.fileExists(atPath: url.path) ? .ready(url) : .idle
    }

    private func load(_ file: FileRef, named name: String) {
        switch state(of: file, named: name) {
        case .idle, .failed:
            states[file.id] = .fetching(fraction: nil)
            Task { await fetch(file, named: name) }
        case .fetching, .waiting, .ready:
            break
        }
    }

    private func location(of file: FileRef, named name: String) -> URL {
        folder.appendingPathComponent(Self.fileName(of: file.id, named: name))
    }

    public nonisolated static func prune(folder: URL, olderThan cutoff: Date) {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files {
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantFuture
            if modified < cutoff { try? FileManager.default.removeItem(at: file) }
        }
    }

    nonisolated static func fileName(of file: FileID, named name: String) -> String {
        let kind = (name as NSString).pathExtension.filter { $0.isLetter || $0.isNumber }
        return kind.isEmpty ? "\(file)" : "\(file).\(kind)"
    }

    private func fetch(_ file: FileRef, named name: String) async {
        let id = file.id
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let transfer = files.fetch(file, to: FileLocation(root: AppFolder.attachments.rawValue, path: Self.fileName(of: id, named: name)))
        for await progress in transfer.progress {
            switch progress.state {
            case .done:
                states[id] = .ready(location(of: file, named: name))
                return
            case .failed(let error):
                states[id] = .failed(error)
                return
            case .waitingForSource, .waitingForDirectPath:
                states[id] = .waiting
            case .running, .paused:
                let total = Double(progress.total)
                states[id] = .fetching(fraction: total > 0 ? min(1, Double(progress.reusedLocally + progress.downloaded) / total) : nil)
            }
        }
        switch states[id] {
        case .fetching, .waiting: states[id] = .failed(.unreachable)
        default: break
        }
    }
}
