import EngineReleases
import Foundation
import PotooBuildHost
import PotooInterface

/// Programs and libraries an engine's scripts start by name, as conda-forge builds them, beside the
/// ones that come as a release of their own.
public struct EnginePrograms: Hashable, Sendable {
    public static let micromamba = FetchedTool(
        name: "micromamba",
        download: Download(
            url: "https://github.com/mamba-org/micromamba-releases/releases/download/2.10.0-1/micromamba-osx-arm64.tar.bz2",
            sha256: "sha256:9288bb5412a65b1f71ee0651292750fe53c91bd49561707a5d4d164d6afdeb6f",
            bytes: 7_186_514
        ),
        program: "bin/micromamba"
    )

    private let tools: URL
    private let folder: URL
    private let packages: [Download]
    private let releases: [FetchedTool]
    private let libraries: [CompiledLibrary]
    private let micromamba: FetchedTool

    public init(engine: EngineID, packages: [Download], releases: [FetchedTool] = [], libraries: [CompiledLibrary] = [], tools: URL, micromamba: FetchedTool = Self.micromamba) {
        self.tools = tools
        folder = tools.appending(path: "\(engine.rawValue)-programs-\(EngineToolset.mark(packages.map(\.sha256.rawValue)))", directoryHint: .isDirectory)
        self.packages = packages
        self.releases = releases
        self.libraries = libraries
        self.micromamba = micromamba
    }

    public var isReady: Bool {
        EngineToolset.isWhole(folder) && (releases + libraries.map(\.source)).allSatisfy { $0.isReady(in: tools) }
    }

    var left: Int64? {
        let own = (releases + libraries.map(\.source)).map { $0.left(in: tools) }
        return (own + (EngineToolset.isWhole(folder) ? [] : [micromamba.left(in: tools), packages.map(\.bytes).sum])).sum
    }

    public func adding(to environment: ToolEnvironment) -> ToolEnvironment {
        let folders = [folder.appending(path: "bin").path] + releases.map { $0.program(in: tools).deletingLastPathComponent().path }
        let loaded = libraries.map { $0.folder(in: tools) } + [folder.appending(path: "lib")]
        return ToolEnvironment(
            path: (folders + [environment.path]).joined(separator: ":"),
            variables: environment.variables.merging(["DYLD_FALLBACK_LIBRARY_PATH": (loaded.map(\.path) + ["/usr/local/lib", "/usr/lib"]).joined(separator: ":")]) { $1 }
        )
    }

    public func prepare(_ environment: ToolEnvironment) async throws(Reason) {
        for release in releases + libraries.map(\.source) { try await release.prepare(in: tools, environment: environment) }
        guard !EngineToolset.isWhole(folder) else { return }
        let own = tools.appending(path: "micromamba", directoryHint: .isDirectory), list = own.appending(path: "packages.txt")
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true, reason: "engine-tools")
        let program = try await micromamba.prepare(in: tools, environment: environment)
        do {
            try Data((["@EXPLICIT"] + packages.map { "\($0.url)#\($0.sha256.rawValue)" }).joined(separator: "\n").utf8).write(to: list)
        } catch {
            throw Reason(error)
        }
        let inItsOwnHome = ToolEnvironment(path: environment.path, variables: environment.variables.merging(["HOME": own.path, "MAMBA_ROOT_PREFIX": own.path]) { $1 })
        try await NetworkStep(writes: [own, folder], expecting: packages.map(\.bytes).sum, unpacks: true).persist { [folder] () async throws(Reason) in
            try FileCloner.remove(folder)
            _ = try await Tool.output(program, ["create", "--yes", "--quiet", "--no-rc", "--platform", "osx-arm64", "--prefix", folder.path, "--file", list.path], environment: inItsOwnHome)
        }
        try EngineToolset.markWhole(folder)
        try FileCloner.remove(own)
    }

    func remove() throws(Reason) { try FileCloner.remove(folder) }

    /// Compiles what is still missing of the libraries; `environment` names the Xcode to use.
    public func compile(with compiler: [String] = ["/usr/bin/xcrun", "clang"], environment: ToolEnvironment) async throws(Reason) {
        for library in libraries { try await library.compile(in: tools, with: compiler, environment: environment) }
    }
}
