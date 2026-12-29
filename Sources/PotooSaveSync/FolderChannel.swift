import Foundation
import PotooInterface

/// Saves through a folder the player picked. Whatever keeps that folder the same on their devices carries them: iCloud Drive, a sync app, a shared drive.
public struct FolderChannel: SaveChannel {
    static let name = "Potoo"

    public let files: any ChannelFiles
    private let inner: String?
    private let picked: @Sendable () async throws(Reason) -> URL
    private let signals: @Sendable () -> AsyncStream<Void>

    /// `inner` is what `prepare` returned for the folder that `picked` opens; `signals` tells when something in it may have changed.
    public init(files: any ChannelFiles, inner: String?, picked: @escaping @Sendable () async throws(Reason) -> URL, signals: @escaping @Sendable () -> AsyncStream<Void>) {
        self.files = files
        self.inner = inner
        self.picked = picked
        self.signals = signals
    }

    /// Makes the place for saves in a folder the player just picked, unless another device made it already, and returns which folder in it that is: none when the picked one is Potoo's itself, so devices agree whether they picked it or the one it is in. `tryOut` throws when saves can't be kept there.
    public static func prepare(_ picked: URL, files: any ChannelFiles, apart own: [URL], tryOut: (URL) async throws(Reason) -> Void) async throws(Reason) -> String? {
        let inner = picked.lastPathComponent == name ? nil : name
        let root = root(in: picked, inner), saves = SaveFolders(shared: root).saves
        let here = [root, saves].map(real), own = own.map(real)
        guard !own.contains(where: { own in here.contains { GameFolderList.covers(own, $0) || GameFolderList.covers($0, own) } }) else { throw .saveFolderInUse }
        guard !leadsAway(picked, inner) else { throw .saveFolderUnfit }
        let made = [saves, root].filter { FolderPresence.of($0) != .connected }
        try files.create(saves)
        do throws(Reason) {
            try await tryOut(saves)
        } catch {
            for folder in made { rmdir(folder.path) }
            throw error
        }
        return inner
    }

    public func status() async -> SaveCloudStatus {
        do {
            _ = try await folder()
            return .available
        } catch {
            return .unavailable(error)
        }
    }

    /// Never made here: a folder that is gone isn't one without saves.
    public func folder() async throws(Reason) -> URL {
        let picked = try await picked(), root = Self.root(in: picked, inner)
        guard FolderPresence.of(SaveFolders(shared: root).saves) == .connected else { throw .saveFolderMissing }
        guard !Self.leadsAway(picked, inner) else { throw .saveFolderUnfit }
        return root
    }

    public func changes() -> AsyncStream<[URL]> {
        let (changes, continuation) = AsyncStream.makeStream(of: [URL].self)
        let signals = signals()
        let following = Task {
            var known = await contents() ?? [:]
            for await _ in signals {
                guard let now = await contents() else { continue }
                let changed = Set(now.keys).union(known.keys).filter { now[$0] != known[$0] }
                known = now
                if !changed.isEmpty { continuation.yield(Array(changed)) }
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in following.cancel() }
        return changes
    }

    private struct Contents: Equatable {
        var modified: Date?
        var size: Int?
    }

    private func contents() async -> [URL: Contents]? {
        guard let root = try? await folder(), let found = try? files.files(under: SaveFolders(shared: root).saves) else { return nil }
        return Dictionary(found.map { file in
            let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return (file, Contents(modified: values?.contentModificationDate, size: values?.fileSize))
        }) { first, _ in first }
    }

    /// Whether `Potoo` or `Saves` in the picked folder is a link: what carries the folder carries the link and not the saves behind it.
    private static func leadsAway(_ picked: URL, _ inner: String?) -> Bool {
        let root = root(in: picked, inner), made = [SaveFolders(shared: root).saves] + (inner == nil ? [] : [root])
        return made.contains { (try? FileManager.default.destinationOfSymbolicLink(atPath: $0.path)) != nil }
    }

    /// Where a folder is without the links on the way there, also one that isn't made yet.
    private static func real(_ folder: URL) -> String {
        guard folder.path != "/", !FileManager.default.fileExists(atPath: folder.path) else { return folder.resolvingSymlinksInPath().path }
        return URL(fileURLWithPath: real(folder.deletingLastPathComponent())).appendingPathComponent(folder.lastPathComponent).path
    }

    private static func root(in picked: URL, _ inner: String?) -> URL {
        inner.map { picked.appendingPathComponent($0, isDirectory: true) } ?? picked
    }
}
