import Foundation
import PotooBuildHost
import PotooInterface

/// A Python of an engine's own, which the host makes with uv, so nothing of the Mac's is used or
/// changed. No folder in its path may have a space in its name, which some engines' tools can't take.
public struct PythonEnvironment: Codable, Hashable, Sendable {
    public static let uv = Download(
        url: "https://github.com/astral-sh/uv/releases/download/0.14.0/uv-aarch64-apple-darwin.tar.gz",
        sha256: "sha256:9f29a3f22aff771cb5695eb5e3f77e359177e6d09ea0278b0aa3928ec6b63fb1"
    )

    public static var usualTools: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Caches/Potoo/engine-tools", directoryHint: .isDirectory)
    }

    private struct Made: Codable, Hashable {
        var version: String
        var packages: [String]
    }

    /// What every engine's shares: uv, the Pythons it fetched and its cache.
    private let tools: URL
    private let folder: URL
    private let version: String
    private let packages: [String]
    private let uv: Download

    public init(engine: EngineID, version: String, packages: [String] = [], tools: URL = Self.usualTools, uv: Download = Self.uv) {
        self.tools = tools
        folder = tools.appending(path: engine.rawValue, directoryHint: .isDirectory)
        self.version = version
        self.packages = packages
        self.uv = uv
    }

    public var python: String { folder.appending(path: "bin/python3").path }

    /// False too while it was made for an earlier recipe.
    public var isReady: Bool {
        FileManager.default.fileExists(atPath: python) && (try? made.read()) == wanted
    }

    private var made: StoredFile<Made> { StoredFile(folder.appending(path: "potoo.json")) }
    private var wanted: Made { Made(version: version, packages: packages) }

    public func prepare(path: String) async throws(Reason) {
        guard !isReady else { return }
        let environment = ToolEnvironment(path: path, variables: [
            "UV_PYTHON_INSTALL_DIR": tools.appending(path: "python").path,
            "UV_CACHE_DIR": tools.appending(path: "uv-cache").path,
            "UV_NO_CONFIG": "1",
        ])
        let program = try await program(environment)
        try FileCloner.remove(folder)
        _ = try await Tool.output(program, ["venv", "--quiet", "--managed-python", "--python", version, folder.path], environment: environment)
        if !packages.isEmpty {
            _ = try await Tool.output(program, ["pip", "install", "--quiet", "--python", python] + packages, environment: environment)
        }
        try made.write(wanted)
    }

    private func program(_ environment: ToolEnvironment) async throws(Reason) -> String {
        let place = tools.appending(path: "uv-\(uv.sha256.rawValue.suffix(12))", directoryHint: .isDirectory), program = place.appending(path: "uv").path
        guard !FileManager.default.fileExists(atPath: program) else { return program }
        let archive = tools.appending(path: "uv.tar.gz"), unpacked = tools.appending(path: "uv.unpacked", directoryHint: .isDirectory)
        try FileCloner.remove(unpacked)
        try FileManager.default.createDirectory(at: unpacked, withIntermediateDirectories: true, reason: "engine-tools")
        try await uv.fetch(to: archive, environment: environment)
        _ = try await Tool.output("/usr/bin/tar", ["-xzf", archive.path, "-C", unpacked.path, "--strip-components", "1"], environment: environment)
        try FileCloner.remove(place)
        try FileCloner.move(unpacked, to: place)
        try FileCloner.remove(archive)
        return program
    }
}
