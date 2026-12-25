import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface

public struct MacNativeConfig: Codable, Sendable {
    public var repository: String
    public var python: String
    /// It never leaves the host.
    public var keys: String
    /// A folder of the console's own files, which a few games take their fonts or faces from.
    public var firmware: String?
    /// Where the engine's tools keep their downloads. No folder in its path may have a space in its
    /// name, since a library they make can't be made there.
    public var home: String
    public var path: String
    /// Nil when the repository and the Python were put here by hand.
    public var source: EngineSource?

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
            path: try container.decode(String.self, forKey: .path),
            source: try container.decodeIfPresent(EngineSource.self, forKey: .source)
        )
    }

    private static var usualHome: String {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Caches/Potoo/macnative").path
    }

    func environment(with developer: String? = nil) -> ToolEnvironment {
        var variables = ["HOME": home, "MNG_LANG": "en"]
        variables["DEVELOPER_DIR"] = developer
        return ToolEnvironment(path: path, variables: variables)
    }

    /// Its builder sends errors to its makers unless these files say not to.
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
