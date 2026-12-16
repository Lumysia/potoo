import Foundation
import struct BurrowCore.AttachmentDraft
import struct BurrowCore.AttachmentKeeping
import enum BurrowCore.Limits

public enum MediaLimits {
    public static let momentItems = 9
    public static let messageItems = 9
    public static let commentItems = BurrowCore.Limits.commentAttachments
    public static let fileBytes: Int64 = 256 * 1024 * 1024
    public static let previewBytes = 6 * 1024
    public static let previewPixels = 192
    public static let kept = AttachmentKeeping(mediaTypes: ["image/", "video/"], largestFile: 16 * 1024 * 1024, space: 2 * 1024 * 1024 * 1024)
}

public enum MediaKind: Hashable, Sendable {
    case image
    case video
    case other

    public init(mediaType: String) {
        if mediaType.hasPrefix("image/") {
            self = .image
        } else if mediaType.hasPrefix("video/") {
            self = .video
        } else {
            self = .other
        }
    }
}

public struct MediaDraft: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let url: URL
    public let name: String
    public let mediaType: String
    public let preview: Data
    public let bytes: Int64

    public init(id: UUID = UUID(), url: URL, name: String, mediaType: String, preview: Data, bytes: Int64) {
        self.id = id
        self.url = url
        self.name = name
        self.mediaType = mediaType
        self.preview = preview
        self.bytes = bytes
    }

    public var kind: MediaKind { MediaKind(mediaType: mediaType) }
}

public enum MediaProblem: Hashable, Sendable {
    case tooMany(limit: Int)
    case tooBig(name: String, limit: Int64)
}

public struct MediaSelection: Equatable, Sendable {
    public let limit: Int
    public private(set) var items: [MediaDraft] = []

    public init(limit: Int) {
        self.limit = limit
    }

    public var remaining: Int { limit - items.count }
    public var isEmpty: Bool { items.isEmpty }

    public mutating func add(_ drafts: [MediaDraft]) -> [MediaProblem] {
        var problems: [MediaProblem] = []
        for draft in drafts {
            if draft.bytes > MediaLimits.fileBytes {
                problems.append(.tooBig(name: draft.name, limit: MediaLimits.fileBytes))
            } else if items.count >= limit {
                if !problems.contains(.tooMany(limit: limit)) { problems.append(.tooMany(limit: limit)) }
            } else {
                items.append(draft)
            }
        }
        return problems
    }

    public mutating func remove(_ id: MediaDraft.ID) {
        items.removeAll { $0.id == id }
    }

    public mutating func removeAll() {
        items = []
    }

    public var attachmentDrafts: [AttachmentDraft] {
        items.map { AttachmentDraft(source: .copy($0.url), name: $0.name, mediaType: $0.mediaType, thumbnail: $0.preview) }
    }

    public func discardFiles() {
        for item in items { try? FileManager.default.removeItem(at: item.url) }
    }
}
