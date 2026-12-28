import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A game's art from its Nintendo eShop listing, asked for by title id, so nobody needs a copy of
/// a whole shop database.
public enum ShopArt {
    public enum Kind: String, CaseIterable, Codable, Sendable {
        /// The square art, for a game whose files carry no icon.
        case cover
        /// The wide key art, 1920×1080.
        case banner
    }

    public static let timeout: TimeInterval = 15

    typealias Ask = @Sendable (URL) async throws(Reason) -> (data: Data, status: Int)

    /// False when no shop has the art; throws when that is unknown, because a shop that may have
    /// it didn't answer.
    public static func fetch(_ kind: Kind, of title: TitleID, to file: URL) async throws(Reason) -> Bool {
        guard let image = try await find(kind, of: title, asking: ask) else { return false }
        do {
            try image.write(to: file)
        } catch {
            throw .unexpected
        }
        return true
    }

    static func find(_ kind: Kind, of title: TitleID, asking ask: Ask) async throws(Reason) -> Data? {
        var unknown: Reason?
        do throws(Reason) {
            if let image = try await NintendoStore.image(kind, of: title, asking: ask) { return image }
        } catch {
            unknown = error
        }
        if let image = try await TitleArchive.image(kind, of: title, asking: ask) { return image }
        if let unknown { throw unknown }
        return nil
    }

    /// The image a response carries; nil when the service doesn't know the title. Anything else
    /// leaves the answer unknown.
    static func image(from response: (data: Data, status: Int)) throws(Reason) -> Data? {
        switch response.status {
        case 200 where response.data.starts(with: [0xFF, 0xD8, 0xFF]): response.data
        case 404: nil
        default: throw .unexpected
        }
    }

    private static func ask(_ url: URL) async throws(Reason) -> (data: Data, status: Int) {
        do {
            let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: timeout))
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch {
            throw .offline
        }
    }
}

/// api.nlib.cc, which lists games by title id.
enum TitleArchive {
    static func url(_ kind: ShopArt.Kind, of title: TitleID) -> URL {
        let name = switch kind {
        case .cover: "icon"
        case .banner: "banner"
        }
        return URL(string: "https://api.nlib.cc/nx/\(title)/\(name)")!
    }

    static func image(_ kind: ShopArt.Kind, of title: TitleID, asking ask: ShopArt.Ask) async throws(Reason) -> Data? {
        try ShopArt.image(from: try await ask(url(kind, of: title)))
    }
}

/// Nintendo's own store: the console's link to a game by its title id leads to the game's page,
/// whose data names the title id and the images.
enum NintendoStore {
    static func page(of title: TitleID) -> URL {
        URL(string: "https://ec.nintendo.com/apps/\(title)/US")!
    }

    static func image(_ kind: ShopArt.Kind, of title: TitleID, asking ask: ShopArt.Ask) async throws(Reason) -> Data? {
        let page = try await ask(page(of: title))
        switch page.status {
        case 200: break
        case 404: return nil
        default: throw .unexpected
        }
        guard let url = try imageURL(kind, of: title, inPage: page.data) else { return nil }
        return try ShopArt.image(from: try await ask(url))
    }

    static func imageURL(_ kind: ShopArt.Kind, of title: TitleID, inPage page: Data) throws(Reason) -> URL? {
        guard let start = page.range(of: Data(#"<script id="__NEXT_DATA__""#.utf8)),
              let open = page.range(of: Data(">".utf8), in: start.upperBound..<page.endIndex),
              let close = page.range(of: Data("</script>".utf8), in: open.upperBound..<page.endIndex),
              let content = try? JSONSerialization.jsonObject(with: Data(page[open.upperBound..<close.lowerBound])) as? [String: Any],
              let state = ((content["props"] as? [String: Any])?["pageProps"] as? [String: Any])?["initialApolloState"] as? [String: Any] else { throw .unexpected }
        let product = state.values.lazy.compactMap { $0 as? [String: Any] }.first {
            ($0["applicationId"] as? String)?.uppercased() == title.rawValue.uppercased()
        }
        let (field, size) = switch kind {
        case .cover: (#"productImage({"shape":"square"})"#, "w_1024,h_1024")
        case .banner: ("productImage", "w_1920,h_1080")
        }
        guard let address = (product?[field] as? [String: Any])?["url"] as? String else { return nil }
        return URL(string: address.replacingOccurrences(of: "/q_auto/f_auto/", with: "/c_fill,\(size)/q_auto/f_jpg/"))
    }
}
