import Foundation
import Observation
import PotooInterface
import struct BurrowCore.Attachment
import class BurrowCore.Burrow
import enum BurrowCore.BurrowError
import struct BurrowCore.FileID
import struct BurrowCore.FileLocation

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

    private let burrow: Burrow
    private let folder: URL
    private var states: [FileID: State] = [:]

    public init(burrow: Burrow, folder: URL) {
        self.burrow = burrow
        self.folder = folder
        Self.prune(folder: folder, olderThan: Date().addingTimeInterval(-Self.keptDays * 86_400))
    }

    public func state(of attachment: Attachment) -> State {
        if let known = states[attachment.file.id] { return known }
        let url = location(of: attachment)
        return FileManager.default.fileExists(atPath: url.path) ? .ready(url) : .idle
    }

    public func load(_ attachment: Attachment) {
        let id = attachment.file.id
        switch state(of: attachment) {
        case .idle, .failed:
            states[id] = .fetching(fraction: nil)
            Task { await fetch(attachment) }
        case .fetching, .waiting, .ready:
            break
        }
    }

    public func location(of attachment: Attachment) -> URL {
        folder.appendingPathComponent(Self.fileName(of: attachment))
    }

    public nonisolated static func prune(folder: URL, olderThan cutoff: Date) {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files {
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantFuture
            if modified < cutoff { try? FileManager.default.removeItem(at: file) }
        }
    }

    nonisolated static func fileName(of attachment: Attachment) -> String {
        let name = (attachment.name as NSString).pathExtension.filter { $0.isLetter || $0.isNumber }
        return name.isEmpty ? "\(attachment.file.id)" : "\(attachment.file.id).\(name)"
    }

    private func fetch(_ attachment: Attachment) async {
        let id = attachment.file.id
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let transfer = burrow.files.fetch(attachment.file, to: FileLocation(root: AppFolder.attachments.rawValue, path: Self.fileName(of: attachment)))
        for await progress in transfer.progress {
            switch progress.state {
            case .done:
                states[id] = .ready(location(of: attachment))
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
