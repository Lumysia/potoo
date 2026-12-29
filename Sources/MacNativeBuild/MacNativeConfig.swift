import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface

public struct MacNativeConfig: Codable, Sendable {
    public var repository: String
    public var python: String
    public var keys: String
    public var firmware: String?
    /// No folder in its path may have a space in its name, since a library the engine's tools make
    /// can't be made there.
    public var home: String
    public var path: String
    public var source: EngineSource?

    private enum CodingKeys: String, CodingKey {
        case repository, python, keys, firmware, home, path
    }

    public init(repository: String, python: String, keys: String, firmware: String? = nil, home: String? = nil, path: String = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin", source: EngineSource? = nil) {
        self.repository = repository
        self.python = python
        self.keys = keys
        self.firmware = firmware
        self.home = home ?? Self.usualHome
        self.path = path
        self.source = source
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            repository: try container.decode(String.self, forKey: .repository),
            python: try container.decode(String.self, forKey: .python),
            keys: try container.decode(String.self, forKey: .keys),
            firmware: try container.decodeIfPresent(String.self, forKey: .firmware),
            home: try container.decodeIfPresent(String.self, forKey: .home),
            path: try container.decode(String.self, forKey: .path)
        )
    }

    private static var usualHome: String {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Caches/Potoo/macnative").path
    }

    func python(at commit: String) -> String { source?.toolset(at: commit).python.python ?? python }

    func environment(with developer: String? = nil) -> ToolEnvironment {
        var variables = ["HOME": home, "MNG_LANG": "en"]
        variables["DEVELOPER_DIR"] = developer
        return ToolEnvironment(path: path, variables: variables)
    }

    static let sendsNothing = ["usage-stats-off", "build-errors-off", "crash-reports-off"]

    func prepareHome() throws(Reason) {
        if home.contains(" ") { throw Reason.malformed.with(["folder": home, "error": "space"]) }
        let shared = URL(filePath: home).appending(path: "Library/Application Support/MacNativeGames")
        do {
            try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
            for name in Self.sendsNothing { try Data("off\n".utf8).write(to: shared.appending(path: name)) }
        } catch {
            throw Reason(error)
        }
    }

    public static func read(_ file: URL) throws(Reason) -> MacNativeConfig {
        guard let config = try StoredFile<MacNativeConfig>(file).read() else { throw Reason.notFound.with(["file": file.lastPathComponent]) }
        return config
    }
}
