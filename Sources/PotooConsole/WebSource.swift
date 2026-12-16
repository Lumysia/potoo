import Foundation
import PotooInterface
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// What a public source answered for one file.
public enum WebAnswer: Sendable, Equatable {
    /// The source still has the copy `mark` names.
    case unchanged
    /// The source has no such file.
    case missing
    /// The file, and the mark to ask with next time.
    case file(Data, mark: String?)
}

/// Asks a public source for a file, sending the mark of the copy already held so an unchanged
/// file costs no download.
public struct WebSource: Sendable {
    public var get: @Sendable (_ url: URL, _ mark: String?) async throws(Reason) -> WebAnswer

    public init(get: @escaping @Sendable (_ url: URL, _ mark: String?) async throws(Reason) -> WebAnswer) {
        self.get = get
    }

    public static let live = WebSource { url, mark throws(Reason) in
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        if let mark { request.setValue(mark, forHTTPHeaderField: "If-None-Match") }
        let data: Data, response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch is CancellationError {
            throw .cancelled
        } catch {
            throw Reason.offline.with(["host": url.host ?? ""])
        }
        guard let http = response as? HTTPURLResponse else { throw Reason.offline.with(["host": url.host ?? ""]) }
        switch http.statusCode {
        case 200: return .file(data, mark: http.value(forHTTPHeaderField: "ETag"))
        case 304: return .unchanged
        case 404: return .missing
        default: throw Reason.offline.with(["host": url.host ?? "", "status": String(http.statusCode)])
        }
    }
}

/// When a stored copy was last compared with its source, and the mark the source gave it.
struct SourceStamp: Codable, Equatable {
    static let fresh: TimeInterval = 24 * 3600

    var mark: String?
    var checked: Date

    func isFresh(at now: Date) -> Bool {
        now.timeIntervalSince(checked) < Self.fresh && now >= checked
    }

    static func read(_ file: URL) -> SourceStamp? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(SourceStamp.self, from: $0) }
    }

    func write(_ file: URL) throws {
        try JSONEncoder().encode(self).write(to: file, options: .atomic)
    }
}
