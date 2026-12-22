import CoreTransferable
import Foundation
import PhotosUI
import PotooAppModel
import SwiftUI
import UniformTypeIdentifiers

struct PickedFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { PickedFile(url: try MediaImport.copy($0.file)) }
        FileRepresentation(importedContentType: .image) { PickedFile(url: try MediaImport.copy($0.file)) }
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

    /// Copies files from the file browser, which lends them only while it is asked to, so the
    /// copies stay readable until they are sent.
    static func drafts(fromFiles files: [URL]) async -> [MediaDraft] {
        var drafts: [MediaDraft] = []
        for file in files {
            let lent = file.startAccessingSecurityScopedResource()
            defer { if lent { file.stopAccessingSecurityScopedResource() } }
            guard let copy = try? copy(file) else { continue }
            drafts.append(await draft(at: copy))
        }
        return drafts
    }

    fileprivate nonisolated static func copy(_ file: URL) throws -> URL {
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
