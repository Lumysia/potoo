import CoreTransferable
import Foundation
import PhotosUI
import PotooAppModel
import SwiftUI
import UniformTypeIdentifiers

nonisolated struct PickedFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { PickedFile(url: try MediaImport.copy($0.file)) }
        FileRepresentation(importedContentType: .image) { PickedFile(url: try MediaImport.copy($0.file)) }
    }
}

/// What came of picking: what can be sent, and how many of the picked couldn't be read.
nonisolated struct PickedMedia: Sendable {
    var drafts: [MediaDraft] = []
    var unreadable = 0
}

/// Copies and shrinks what was picked, away from the main thread: a large photo takes a while.
nonisolated enum MediaImport {
    @concurrent static func drafts(from items: [PhotosPickerItem]) async -> PickedMedia {
        var picked = PickedMedia()
        for item in items {
            guard let file = try? await item.loadTransferable(type: PickedFile.self) else {
                picked.unreadable += 1
                continue
            }
            picked.drafts.append(await draft(at: file.url))
        }
        return picked
    }

    /// Copies files from the file browser, which lends them only while it is asked to, so the
    /// copies stay readable until they are sent.
    @concurrent static func drafts(fromFiles files: [URL]) async -> PickedMedia {
        var picked = PickedMedia()
        for file in files {
            let lent = file.startAccessingSecurityScopedResource()
            defer { if lent { file.stopAccessingSecurityScopedResource() } }
            guard let copy = try? copy(file) else {
                picked.unreadable += 1
                continue
            }
            picked.drafts.append(await draft(at: copy))
        }
        return picked
    }

    fileprivate static func copy(_ file: URL) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("picked-media", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent("\(UUID().uuidString)-\(file.lastPathComponent)")
        try FileManager.default.copyItem(at: file, to: target)
        return target
    }

    private static func draft(at url: URL) async -> MediaDraft {
        let type = UTType(filenameExtension: url.pathExtension)
        let mediaType = type?.preferredMIMEType ?? "application/octet-stream"
        let kind = MediaKind(mediaType: mediaType)
        let preview = await MediaPreview.make(from: url, kind: kind) ?? Data()
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        let name = String(url.lastPathComponent.dropFirst(UUID().uuidString.count + 1))
        guard kind == .image, let shown = MediaDisplay.copy(of: url, named: name, bytes: bytes) else {
            return MediaDraft(url: url, name: name, mediaType: mediaType, preview: preview, bytes: bytes)
        }
        let original = MediaDraft.Original(url: url, name: name, mediaType: mediaType, bytes: bytes)
        return MediaDraft(url: shown.url, name: shown.name, mediaType: shown.mediaType, preview: preview, bytes: shown.bytes, original: original)
    }

    static func discard(_ drafts: [MediaDraft]) {
        for file in drafts.flatMap(\.files) { try? FileManager.default.removeItem(at: file) }
    }
}
