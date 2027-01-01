import Foundation
import PotooInterface

public actor GameCovers {
    public typealias ShopFetch = @Sendable (TitleID, URL) async throws(Reason) -> Bool

    private enum Art: String {
        case cover
        case banner
    }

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
    private var fetching: [Digest: Task<URL?, Never>] = [:]
    private var failed: [Digest: ContinuousClock.Instant] = [:]
    private let retryDelay: Duration
    private var remembered: [String: [String: String]]?

    public init(
        client: any BuildServiceClient,
        folder: URL,
        languages: [String] = Locale.preferredLanguages,
        retryDelay: Duration = .seconds(60),
        shop: @escaping ShopFetch = { _, _ in false }
    ) {
        self.client = client
        self.shop = shop
        self.folder = folder
        self.languages = languages
        self.retryDelay = retryDelay
    }

    public func cover(of item: LibraryItem) async -> URL? {
        await image(.cover, of: item) { [languages] game in game.cover(for: languages) }
    }

    public func banner(of item: LibraryItem) async -> URL? {
        await image(.banner, of: item) { $0.banner }
    }

    public func cover(of game: HostGame, from host: PersonRef) async -> URL? {
        game.cover(for: languages).flatMap { image($0, from: host) }
    }

    public func banner(of game: HostGame, from host: PersonRef) async -> URL? {
        game.banner.flatMap { image($0, from: host) }
    }

    private func image(_ art: Art, of item: LibraryItem, _ pick: (HostGame) -> CoverImage?) async -> URL? {
        let title = item.entry.title.rawValue
        guard let (cover, host) = await offered(item, pick) else {
            guard let digest = known()[title]?[art.rawValue] else { return nil }
            let file = folder.appendingPathComponent(Self.name(of: Digest(digest)))
            return FileManager.default.fileExists(atPath: file.path) ? file : nil
        }
        remember(cover.digest, as: art, of: title)
        return image(cover, from: host)
    }

    private var index: URL { folder.appendingPathComponent("art.json") }

    private func known() -> [String: [String: String]] {
        if let remembered { return remembered }
        let read = (try? Data(contentsOf: index)).flatMap { try? JSONDecoder().decode([String: [String: String]].self, from: $0) } ?? [:]
        remembered = read
        return read
    }

    private func remember(_ digest: Digest, as art: Art, of title: String) {
        var all = known()
        guard all[title]?[art.rawValue] != digest.rawValue else { return }
        all[title, default: [:]][art.rawValue] = digest.rawValue
        remembered = all
        guard let data = try? JSONEncoder().encode(all) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: index, options: .atomic)
    }

    private func image(_ cover: CoverImage, from host: PersonRef) -> URL? {
        let file = folder.appendingPathComponent(Self.name(of: cover.digest))
        if FileManager.default.fileExists(atPath: file.path) { return file }
        _ = fetching(cover, from: host, to: file)
        return nil
    }

    private func fetching(_ cover: CoverImage, from host: PersonRef, to file: URL) -> Task<URL?, Never>? {
        if let last = failed[cover.digest], ContinuousClock.now - last < retryDelay { return nil }
        if let running = fetching[cover.digest] { return running }
        let task = Task { await fetch(cover, from: host, to: file) }
        fetching[cover.digest] = task
        return task
    }

    public func cover(of title: TitleID) async -> URL? {
        for host in await client.hosts() {
            guard let cover = await client.catalog(of: host.id)?.games.first(where: { $0.title == title })?.cover(for: languages) else { continue }
            let file = folder.appendingPathComponent(Self.name(of: cover.digest))
            if FileManager.default.fileExists(atPath: file.path) { return file }
            if let found = await fetching(cover, from: host.id, to: file)?.value { return found }
        }
        return await shopBanner(of: title)
    }

    public func shopBanner(of title: TitleID) async -> URL? {
        let file = folder.appendingPathComponent("shop-\(title.rawValue).jpg")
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

    /// An image that arrived, or that may be asked for again after it couldn't be fetched.
    public nonisolated func changes() -> AsyncStream<Digest> {
        hub.subscribe()
    }

    private func offered(_ item: LibraryItem, _ pick: (HostGame) -> CoverImage?) async -> (CoverImage, PersonRef)? {
        var hosts = [item.entry.host]
        if let chosen = item.choice?.host, chosen != item.entry.host { hosts.append(chosen) }
        for host in hosts {
            let game = await client.catalog(of: host)?.games.first { $0.title == item.entry.title }
            if let image = game.flatMap(pick) { return (image, host) }
        }
        return nil
    }

    private func fetch(_ cover: CoverImage, from host: PersonRef, to file: URL) async -> URL? {
        let partial = file.appendingPathExtension("partial")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try await client.fetchCover(cover, from: host, to: partial)
            try FileManager.default.moveItem(at: partial, to: file)
            fetching[cover.digest] = nil
            hub.send(cover.digest)
            return file
        } catch {
            fetching[cover.digest] = nil
            failed[cover.digest] = .now
            Task { [hub, retryDelay] in
                try? await Task.sleep(for: retryDelay)
                hub.send(cover.digest)
            }
            return nil
        }
    }

    private static func name(of digest: Digest) -> String {
        String(digest.rawValue.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" })
    }
}
