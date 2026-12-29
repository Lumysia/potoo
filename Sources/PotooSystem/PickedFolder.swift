#if canImport(Darwin)
import Foundation
import PotooInterface

/// A folder outside the app that the player gave it. It is the one at the path where it was picked, which is also how a sync app knows it; when that path is empty it is found where it was moved to. It stays open for as long as this lives.
public actor PickedFolder {
    private static let log = Log("picked-folder")
    #if os(macOS)
    private static let resolving: URL.BookmarkResolutionOptions = [.withoutUI, .withoutMounting]
    #else
    private static let resolving: URL.BookmarkResolutionOptions = []
    #endif

    private final class Access: Sendable {
        let url: URL
        private let isHeld: Bool

        init(_ url: URL) {
            self.url = url
            isHeld = url.startAccessingSecurityScopedResource()
        }

        deinit {
            if isHeld { url.stopAccessingSecurityScopedResource() }
        }
    }

    private var bookmark: Data
    private let renewed: @Sendable (Data) async -> Void
    private var access: Access?

    /// `renewed` keeps the bookmark that takes the place of `bookmark`.
    public init(_ bookmark: Data, renewed: @escaping @Sendable (Data) async -> Void) {
        self.bookmark = bookmark
        self.renewed = renewed
    }

    /// What to keep of a folder the player just picked.
    public static func bookmark(of picked: URL) throws(Reason) -> Data {
        let access = Access(picked)
        do {
            return try withExtendedLifetime(access) { try picked.bookmarkData() }
        } catch {
            log.problem("phase=keep code=\((error as NSError).code)")
            throw .saveFolderMissing
        }
    }

    public func open() async throws(Reason) -> URL {
        if let access, Self.isThere(access.url), isOnItsDrive(access.url) { return access.url }
        access = nil
        var isStale = false
        let found: Access
        do {
            found = Access(try URL(resolvingBookmarkData: bookmark, options: Self.resolving, relativeTo: nil, bookmarkDataIsStale: &isStale))
        } catch {
            Self.log.problem("phase=resolve code=\((error as NSError).code)")
            throw missing
        }
        guard Self.isThere(found.url) else { throw missing }
        guard isOnItsDrive(found.url) else { throw disconnected(found.url) }
        access = found
        if isStale, let new = try? found.url.bookmarkData() {
            bookmark = new
            await renewed(new)
        }
        return found.url
    }

    /// When something in the folder may have changed, or it may have come back.
    public nonisolated func signals() -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let following = Task {
                while !Task.isCancelled {
                    let folder = try? await self.open()
                    for await _ in Self.signals(in: folder) {
                        continuation.yield()
                        if (try? await self.open()) != folder { break }
                    }
                }
            }
            continuation.onTermination = { _ in following.cancel() }
        }
    }

    private static func signals(in folder: URL?) -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            var sources = [DriveChanges.stream()]
            #if os(macOS)
            if let folder { sources.append(FolderSignals.stream(trees: [folder], latency: 1)) }
            #else
            if let folder { sources.append(FolderPresenter.changes(in: folder)) }
            #endif
            let following = sources.map { source in Task { for await _ in source { continuation.yield() } } }
            continuation.onTermination = { _ in following.forEach { $0.cancel() } }
        }
    }

    /// A folder in the trash is one the player deleted.
    private static func isThere(_ folder: URL) -> Bool {
        FolderPresence.of(folder) == .connected && !folder.pathComponents.contains { $0 == ".Trash" || $0 == ".Trashes" }
    }

    /// The system also takes another drive of the same name for the one the folder is on.
    private func isOnItsDrive(_ folder: URL) -> Bool {
        let drive = URL.resourceValues(forKeys: [.volumeUUIDStringKey], fromBookmarkData: bookmark)?.volumeUUIDString
        var folder = folder
        folder.removeAllCachedResourceValues()
        return drive == nil || drive == (try? folder.resourceValues(forKeys: [.volumeUUIDStringKey]))?.volumeUUIDString
    }

    private func disconnected(_ folder: URL) -> Reason {
        Reason.saveFolderDisconnected.with(["volume": FolderPresence.volumeName(of: folder)])
    }

    private var missing: Reason {
        guard let path = URL.resourceValues(forKeys: [.pathKey], fromBookmarkData: bookmark)?.path else { return .saveFolderMissing }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        guard FolderPresence.of(folder) == .disconnected else { return .saveFolderMissing }
        return disconnected(folder)
    }
}
#endif
