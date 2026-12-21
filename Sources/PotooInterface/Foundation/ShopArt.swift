import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A game's wide key art: the 1920×1080 banner of its Nintendo eShop listing, served per title
/// id by api.nlib.cc, so the host needs no copy of a whole shop database.
public enum ShopArt {
    public static let timeout: TimeInterval = 15

    public static func bannerURL(of title: TitleID) -> URL {
        URL(string: "https://api.nlib.cc/nx/\(title.rawValue.uppercased())/banner")!
    }

    public static func fetch(_ title: TitleID, to file: URL) async throws(Reason) -> Bool {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: URLRequest(url: bannerURL(of: title), timeoutInterval: timeout))
        } catch {
            throw .offline
        }
        guard let image = try banner(from: data, status: (response as? HTTPURLResponse)?.statusCode ?? 0) else { return false }
        do {
            try image.write(to: file)
        } catch {
            throw .unexpected
        }
        return true
    }

    /// The image a response carries; nil when the service doesn't know the title. Anything else
    /// leaves the answer unknown.
    public static func banner(from data: Data, status: Int) throws(Reason) -> Data? {
        switch status {
        case 200 where data.starts(with: [0xFF, 0xD8, 0xFF]): data
        case 404: nil
        default: throw .unexpected
        }
    }
}
