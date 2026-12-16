import CoreTransferable
import Foundation
import PhotosUI
import PotooAppModel
import SwiftUI
import UniformTypeIdentifiers

struct PickedFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { PickedFile(url: try copy($0.file)) }
        FileRepresentation(importedContentType: .image) { PickedFile(url: try copy($0.file)) }
    }

    static func copy(_ file: URL) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("picked-media", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent("\(UUID().uuidString)-\(file.lastPathComponent)")
        try FileManager.default.copyItem(at: file, to: target)
        return target
    }
}

enum MediaImport {
    static func drafts(from items: [PhotosPickerItem]) async -> [MediaDraft] {
        var drafts: [MediaDraft] = []
        for item in items {
            guard let picked = try? await item.loadTransferable(type: PickedFile.self) else { continue }
            drafts.append(await draft(at: picked.url))
        }
        return drafts
    }

    /// Drafts of files the app holds itself, each from a copy, since a sent draft's file is discarded.
    static func drafts(copying files: [URL]) async -> [MediaDraft] {
        var drafts: [MediaDraft] = []
        for file in files {
            guard let copy = try? PickedFile.copy(file) else { continue }
            drafts.append(await draft(at: copy))
        }
        return drafts
    }

    private static func draft(at url: URL) async -> MediaDraft {
        let type = UTType(filenameExtension: url.pathExtension)
        let mediaType = type?.preferredMIMEType ?? "application/octet-stream"
        let kind = MediaKind(mediaType: mediaType)
        let preview = await MediaPreview.make(from: url, kind: kind) ?? Data()
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        return MediaDraft(url: url, name: String(url.lastPathComponent.dropFirst(UUID().uuidString.count + 1)), mediaType: mediaType, preview: preview, bytes: bytes)
    }

    static func discard(_ drafts: [MediaDraft]) {
        for draft in drafts { try? FileManager.default.removeItem(at: draft.url) }
    }
}
