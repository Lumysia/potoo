import Foundation
import PotooInterface
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

extension GitHubReleases {
    /// Asks GitHub from inside the app.
    public static let session: Get = { url, kind throws(Reason) in
        guard let address = URL(string: url) else { throw Reason.malformed.with(["address": url]) }
        var request = URLRequest(url: address, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue(kind, forHTTPHeaderField: "Accept")
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw Reason.offline.with(["host": address.host ?? ""])
        }
        try check(response)
        return data
    }

    fileprivate static func check(_ response: URLResponse) throws(Reason) {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw Reason.offline.with(["host": response.url?.host ?? "", "status": "\(status)"]) }
    }
}

extension Download {
    /// Downloads from inside the app. Whoever asks compares the file with `sha256`.
    public func fetch(to target: URL) async throws(Reason) {
        guard let address = URL(string: url) else { throw Reason.malformed.with(["address": url]) }
        let (file, response): (URL, URLResponse)
        do {
            (file, response) = try await URLSession.shared.download(from: address)
        } catch {
            throw Reason.offline.with(["host": address.host ?? ""])
        }
        defer { try? FileManager.default.removeItem(at: file) }
        try GitHubReleases.check(response)
        do {
            try FileManager.default.moveItem(at: file, to: target)
        } catch {
            throw Reason(error)
        }
    }
}
