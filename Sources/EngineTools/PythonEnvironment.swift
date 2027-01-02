import EngineReleases
import Foundation
import PotooBuildHost
import PotooInterface

/// No folder in its path may have a space in its name, which some engines' tools can't take.
public struct PythonEnvironment: Hashable, Sendable {
    /// What the interpreter and each package weigh as downloads, the packages by their names.
    public struct Sizes: Codable, Hashable, Sendable {
        public var interpreter: Int64
        public var packages: [String: Int64]

        public init(interpreter: Int64, packages: [String: Int64]) {
            self.interpreter = interpreter
            self.packages = packages
        }
    }

    public static let uv = FetchedTool(
        name: "uv",
        download: Download(
            url: "https://github.com/astral-sh/uv/releases/download/0.14.0/uv-aarch64-apple-darwin.tar.gz",
            sha256: "sha256:9f29a3f22aff771cb5695eb5e3f77e359177e6d09ea0278b0aa3928ec6b63fb1",
            bytes: 14_761_448
        ),
        program: "uv",
        isInFolder: true
    )

    private let tools: URL
    private let folder: URL
    private let version: String
    private let packages: [String]
    private let uv: FetchedTool
    private let sizes: Sizes?

    public init(engine: EngineID, version: String, packages: [String] = [], sizes: Sizes? = nil, tools: URL, uv: FetchedTool = Self.uv) {
        self.tools = tools
        folder = tools.appending(path: "\(engine.rawValue)-python-\(EngineToolset.mark([version] + packages))", directoryHint: .isDirectory)
        self.version = version
        self.packages = packages
        self.uv = uv
        self.sizes = sizes
    }

    /// The folder's name says what is in it.
    public static func == (one: PythonEnvironment, other: PythonEnvironment) -> Bool { one.folder == other.folder }

    public func hash(into hasher: inout Hasher) { hasher.combine(folder) }

    public var python: String { folder.appending(path: "bin/python3").path }

    public var isReady: Bool { FileManager.default.fileExists(atPath: python) && EngineToolset.isWhole(folder) }

    var left: Int64? { isReady ? 0 : [uv.left(in: tools), interpreterLeft, packagesLeft].sum }

    private var interpreterLeft: Int64? {
        let here = (try? FileManager.default.contentsOfDirectory(atPath: tools.appending(path: "python").path)) ?? []
        return here.contains { $0.hasPrefix("cpython-\(version).") } ? 0 : sizes?.interpreter
    }

    /// uv keeps the packages of the environments it made.
    private var packagesLeft: Int64? {
        let others = ((try? FileManager.default.contentsOfDirectory(atPath: tools.path)) ?? []).map { tools.appending(path: $0, directoryHint: .isDirectory) }.filter(EngineToolset.isWhole)
        let kept = Set(others.compactMap { try? String(contentsOf: Self.list(in: $0), encoding: .utf8) }.flatMap { $0.split(separator: "\n").map(String.init) })
        return packages.filter { !kept.contains($0) }.map { sizes?.packages[String($0.prefix { $0 != "=" })] }.sum
    }

    private static func list(in folder: URL) -> URL { folder.appending(path: "requirements.txt") }

    public func prepare(path: String) async throws(Reason) {
        guard !isReady else { return }
        let environment = ToolEnvironment(path: path, variables: [
            "UV_PYTHON_INSTALL_DIR": tools.appending(path: "python").path,
            "UV_CACHE_DIR": tools.appending(path: "uv-cache").path,
            "UV_NO_CONFIG": "1",
        ])
        let program = try await uv.prepare(in: tools, environment: environment)
        try FileCloner.remove(folder)
        let arriving = [tools.appending(path: "python"), tools.appending(path: "uv-cache"), folder], packagesLeft = packagesLeft
        try await NetworkStep(writes: arriving, expecting: interpreterLeft, unpacks: true).run(program, ["venv", "--quiet", "--clear", "--managed-python", "--python", version, folder.path], environment: environment)
        if !packages.isEmpty {
            let list = Self.list(in: folder)
            do {
                try Data(packages.joined(separator: "\n").utf8).write(to: list)
            } catch {
                throw Reason(error)
            }
            try await NetworkStep(writes: arriving, expecting: packagesLeft, unpacks: true).run(program, ["pip", "install", "--quiet", "--require-hashes", "--python", python, "--requirement", list.path], environment: environment)
        }
        try EngineToolset.markWhole(folder)
    }

    func remove() throws(Reason) { try FileCloner.remove(folder) }
}
