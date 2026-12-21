import Foundation
import PotooInterface

/// Each library game's cover and wide art on this device. The latest catalog of the game's host
/// says which images it has; each is fetched once by digest into the covers folder and read
/// from there.
public actor GameCovers {
    public typealias ShopFetch = @Sendable (TitleID, URL) async throws(Reason) -> Bool

    private enum ShopBanner {
        case found(URL)
        case unknown
        case unreachable
    }

    private let client: any BuildServiceClient
    private let shop: ShopFetch
    private var shopBanners: [TitleID: Task<ShopBanner, Never>] = [:]
    private let folder: URL
    private let languages: [String]
    private let hub = EventHub<Digest>()
    private var fetching: Set<Digest> = []
    private var failed: Set<Digest> = []

    public init(
        client: any BuildServiceClient,
        folder: URL,
        languages: [String] = Locale.preferredLanguages,
        shop: @escaping ShopFetch = { (title, file) async throws(Reason) -> Bool in try await ShopArt.fetch(title, to: file) }
    ) {
        self.client = client
        self.shop = shop
        self.folder = folder
        self.languages = languages
    }

    /// The cover's file, or nil while it is fetched or when no host offers one. A finished fetch
    /// is announced by `changes()`.
    public func cover(of item: LibraryItem) async -> URL? {
        await image(of: item) { [languages] game in game.cover(for: languages) }
    }

    /// The game's wide art (`HostGame.banner`), on the same terms as its cover.
    public func banner(of item: LibraryItem) async -> URL? {
        await image(of: item) { $0.banner }
    }

    /// The cover of a game a host offers that isn't in the library yet, on the same terms.
    public func cover(of game: HostGame, from host: PersonID) async -> URL? {
        guard let cover = game.cover(for: languages) else { return nil }
        return image(cover, from: host)
    }

    private func image(of item: LibraryItem, _ pick: (HostGame) -> CoverImage?) async -> URL? {
        guard let (cover, host) = await offered(item, pick) else { return nil }
        return image(cover, from: host)
    }

    private func image(_ cover: CoverImage, from host: PersonID) -> URL? {
        let file = folder.appendingPathComponent(Self.name(of: cover.digest))
        if FileManager.default.fileExists(atPath: file.path) { return file }
        if !fetching.contains(cover.digest), !failed.contains(cover.digest) {
            fetching.insert(cover.digest)
            Task { await fetch(cover, from: host, to: file) }
        }
        return nil
    }

    public func shopBanner(of title: TitleID) async -> URL? {
        let file = folder.appendingPathComponent("shop-\(title.rawValue.lowercased()).jpg")
        if FileManager.default.fileExists(atPath: file.path) { return file }
        let task = shopBanners[title] ?? Task { [shop, folder] in
            let partial = file.appendingPathExtension("partial")
            do throws(Reason) {
                do {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                } catch {
                    return .unreachable
                }
                guard try await shop(title, partial) else { return .unknown }
                try? FileManager.default.removeItem(at: file)
                do {
                    try FileManager.default.moveItem(at: partial, to: file)
                } catch {
                    return .unreachable
                }
                return .found(file)
            } catch {
                try? FileManager.default.removeItem(at: partial)
                return .unreachable
            }
        }
        shopBanners[title] = task
        switch await task.value {
        case .found(let url):
            return url
        case .unknown:
            return nil
        case .unreachable:
            shopBanners[title] = nil
            return nil
        }
    }

    public nonisolated func changes() -> AsyncStream<Digest> {
        hub.subscribe()
    }

    private func offered(_ item: LibraryItem, _ pick: (HostGame) -> CoverImage?) async -> (CoverImage, PersonID)? {
        var hosts = [item.entry.host]
        if let chosen = item.choice?.host, chosen != item.entry.host { hosts.append(chosen) }
        for host in hosts {
            let game = await client.catalog(of: host)?.games.first { $0.title == item.entry.title }
            if let image = game.flatMap(pick) { return (image, host) }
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
