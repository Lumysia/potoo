import Foundation
import PotooBuildHost
import PotooInterface

/// No folder in its path may have a space in its name, which some engines' tools can't take.
public struct PythonEnvironment: Hashable, Sendable {
    public static let uv = FetchedTool(
        name: "uv",
        download: Download(
            url: "https://github.com/astral-sh/uv/releases/download/0.14.0/uv-aarch64-apple-darwin.tar.gz",
            sha256: "sha256:9f29a3f22aff771cb5695eb5e3f77e359177e6d09ea0278b0aa3928ec6b63fb1"
        ),
        program: "uv",
        isInFolder: true
    )

    public static var usualTools: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Caches/Potoo/engine-tools", directoryHint: .isDirectory)
    }

    private let tools: URL
    private let folder: URL
    private let version: String
    private let packages: [String]
    private let uv: FetchedTool

    public init(engine: EngineID, version: String, packages: [String] = [], tools: URL = Self.usualTools, uv: FetchedTool = Self.uv) {
        self.tools = tools
        folder = tools.appending(path: "\(engine.rawValue)-python-\(EngineToolset.mark([version] + packages))", directoryHint: .isDirectory)
        self.version = version
        self.packages = packages
        self.uv = uv
    }

    public var python: String { folder.appending(path: "bin/python3").path }

    public var isReady: Bool { FileManager.default.fileExists(atPath: python) && EngineToolset.isWhole(folder) }

    public func prepare(path: String) async throws(Reason) {
        guard !isReady else { return }
        let environment = ToolEnvironment(path: path, variables: [
            "UV_PYTHON_INSTALL_DIR": tools.appending(path: "python").path,
            "UV_CACHE_DIR": tools.appending(path: "uv-cache").path,
            "UV_NO_CONFIG": "1",
        ])
        let program = try await uv.prepare(in: tools, environment: environment)
        try FileCloner.remove(folder)
        _ = try await Tool.output(program, ["venv", "--quiet", "--managed-python", "--python", version, folder.path], environment: environment)
        if !packages.isEmpty {
            let list = folder.appending(path: "requirements.txt")
            do {
                try Data(packages.joined(separator: "\n").utf8).write(to: list)
            } catch {
                throw Reason(error)
            }
            _ = try await Tool.output(program, ["pip", "install", "--quiet", "--require-hashes", "--python", python, "--requirement", list.path], environment: environment)
        }
        try EngineToolset.markWhole(folder)
    }

    func remove() throws(Reason) { try FileCloner.remove(folder) }
}
