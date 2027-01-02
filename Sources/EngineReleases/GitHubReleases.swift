import Foundation
import PotooInterface

/// The releases of one repository, as GitHub lists them for anybody.
public struct GitHubReleases: Sendable {
    public typealias Get = @Sendable (_ url: String, _ kind: String) async throws(Reason) -> Data

    public struct Release: Decodable, Sendable {
        public struct Asset: Decodable, Sendable {
            public var name: String
            public var download: Download

            private enum CodingKeys: String, CodingKey {
                case name, url = "browser_download_url", sha256 = "digest", bytes = "size"
            }

            public init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                name = try container.decode(String.self, forKey: .name)
                download = Download(url: try container.decode(String.self, forKey: .url), sha256: try container.decodeIfPresent(Digest.self, forKey: .sha256) ?? "", bytes: try container.decodeIfPresent(Int64.self, forKey: .bytes))
            }
        }

        public var tag: String
        public var isDraft: Bool
        public var isPrerelease: Bool
        public var assets: [Asset]
        var published: String?

        private enum CodingKeys: String, CodingKey {
            case tag = "tag_name", isDraft = "draft", isPrerelease = "prerelease", assets, published = "published_at"
        }

        public func asset(_ name: String) -> Download? { assets.first { $0.name == name }?.download }
    }

    public let repository: String
    private let get: Get

    public init(_ repository: String, get: @escaping Get) {
        self.repository = repository
        self.get = get
    }

    public var origin: String { "https://github.com/\(repository).git" }

    /// The ones that are out, newest first.
    public func list() async throws(Reason) -> [Release] {
        let found: [Release] = try Self.decoded(try await get("https://api.github.com/repos/\(repository)/releases?per_page=50", "application/vnd.github+json"))
        return found.filter { !$0.isDraft }.sorted { ($0.published ?? "") > ($1.published ?? "") }
    }

    /// The newest finished one that has `asset`. One for a later Potoo leaves it out.
    public func newest(with asset: String) async throws(Reason) -> (release: Release, download: Download) {
        for release in try await list() where !release.isPrerelease {
            if let download = release.asset(asset) { return (release, download) }
        }
        throw Reason.needsNewerApp
    }

    public func commit(of release: Release) async throws(Reason) -> String {
        let commit = String(decoding: try await get("https://api.github.com/repos/\(repository)/commits/\(release.tag)", "application/vnd.github.sha"), as: UTF8.self)
        guard commit.count == 40, commit.allSatisfy(\.isHexDigit) else { throw Reason.malformed.with(["commit": release.tag]) }
        return commit
    }

    public func contents(of download: Download) async throws(Reason) -> Data {
        let data = try await get(download.url, "application/octet-stream")
        guard Digest.sha256(of: data) == download.sha256 else { throw Reason.damagedFile.with(["file": URL(string: download.url)?.lastPathComponent ?? download.url]) }
        return data
    }

    public static func decoded<Value: Decodable>(_ data: Data) throws(Reason) -> Value {
        do {
            return try JSONDecoder().decode(Value.self, from: data)
        } catch {
            throw Reason.malformed.with(["error": String(describing: error)])
        }
    }
}
