import Foundation
import PotooInterface

/// Each library game's cover on this device. The latest catalog of the game's host says which
/// image it has; each image is fetched once by digest into the covers folder and read from there.
public actor GameCovers {
    private let client: any BuildServiceClient
    private let folder: URL
    private let languages: [String]
    private let hub = EventHub<Digest>()
    private var fetching: Set<Digest> = []
    private var failed: Set<Digest> = []

    public init(client: any BuildServiceClient, folder: URL, languages: [String] = Locale.preferredLanguages) {
        self.client = client
        self.folder = folder
        self.languages = languages
    }

    /// The cover's file, or nil while it is fetched or when no host offers one. A finished fetch
    /// is announced by `changes()`.
    public func cover(of item: LibraryItem) async -> URL? {
        guard let (cover, host) = await offered(item) else { return nil }
        let file = folder.appendingPathComponent(Self.name(of: cover.digest))
        if FileManager.default.fileExists(atPath: file.path) { return file }
        if !fetching.contains(cover.digest), !failed.contains(cover.digest) {
            fetching.insert(cover.digest)
            Task { await fetch(cover, from: host, to: file) }
        }
        return nil
    }

    public nonisolated func changes() -> AsyncStream<Digest> {
        hub.subscribe()
    }

    private func offered(_ item: LibraryItem) async -> (CoverImage, PersonID)? {
        var hosts = [item.entry.host]
        if let chosen = item.choice?.host, chosen != item.entry.host { hosts.append(chosen) }
        for host in hosts {
            let game = await client.catalog(of: host)?.games.first { $0.title == item.entry.title }
            if let cover = game?.cover(for: languages) { return (cover, host) }
        }
        return nil
    }

    private func fetch(_ cover: CoverImage, from host: PersonID, to file: URL) async {
        let partial = file.appendingPathExtension("partial")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try await client.fetchCover(cover, from: host, to: partial)
            try FileManager.default.moveItem(at: partial, to: file)
            fetching.remove(cover.digest)
            hub.send(cover.digest)
        } catch {
            fetching.remove(cover.digest)
            failed.insert(cover.digest)
        }
    }

    private static func name(of digest: Digest) -> String {
        String(digest.rawValue.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" })
    }
}
