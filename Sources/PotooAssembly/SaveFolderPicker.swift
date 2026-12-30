#if canImport(Darwin)
import Foundation
import PotooICloud
import PotooInterface
import PotooSaveSync
import PotooSaves
import PotooSystem

/// Syncs a person's saves with folders they pick on this device.
struct SaveFolderPicker: PickedSaveFolders {
    let person: PersonRef
    let engines: [any EngineRuntime]
    /// Where the app keeps files of its own, which saves stay out of.
    let own: [URL]

    @MainActor init(of person: PersonRef, on parts: DeviceParts) {
        self.person = person
        engines = parts.engines.saveKeepers(among: parts.platforms)
        own = [parts.root, parts.storage.folder(.installs), Assembly.buildFolders(root: parts.root), Assembly.mods(root: parts.root), Assembly.importFolder(root: parts.root), Assembly.screenshots].compactMap { $0 }
    }

    func keep(_ picked: URL) async throws(Reason) -> KeptFolder {
        let bookmark = try PickedFolder.bookmark(of: picked), folder = PickedFolder(bookmark) { _ in }
        let opened = try await folder.open()
        let inner = try await FolderChannel.prepare(opened, files: ICloudFiles(), apart: own) { saves throws(Reason) in
            for engine in engines { try await engine.tryOut(saves) }
        }
        let name = (try? opened.resourceValues(forKeys: [.localizedNameKey]))?.localizedName ?? opened.lastPathComponent
        return KeptFolder(name: name, bookmark: bookmark, inner: inner)
    }

    func open(_ kept: KeptFolder, renewed: @escaping @Sendable (KeptFolder) async -> Void) -> any SaveCloud {
        let folder = PickedFolder(kept.bookmark) { bookmark in
            var kept = kept
            kept.bookmark = bookmark
            await renewed(kept)
        }
        let channel = FolderChannel(files: ICloudFiles(), inner: kept.inner, picked: { () async throws(Reason) in try await folder.open() }, signals: { folder.signals() })
        return SyncedSaves(over: channel, of: person)
    }
}
#endif
