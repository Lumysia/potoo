import Foundation
import PotooBuildHost
import PotooInterface
import PotooNxnative
import Subprocess
#if canImport(System)
import System
#else
import SystemPackage
#endif

/// Builds games with nxnative through its documented front-end interface: the NSP script with
/// `--work-dir`, `--platform ios-framework` and `--progress json` (nxnative docs/frontends.md).
public struct NXNativeBuilder: EngineBuilder {
    public static let id: EngineID = "nxnative"
    public let packageExtensions: Set<String> = ["nsp", "nsz", "xci", "xcz"]

    public var engine: EngineID { Self.id }
    let config: NXNativeConfig
    private let checkouts: EngineCheckouts
    private let shaderChain: ShaderChain

    public init(config: NXNativeConfig, root: URL) {
        self.config = config
        checkouts = EngineCheckouts(repository: config.repository, folder: root.appending(path: "engines"), environment: config.environment)
        shaderChain = ShaderChain(checkouts: checkouts, python: config.python, environment: config.environment)
    }

    public func isGame(_ application: URL) -> Bool {
        MainModule.title(of: application) != nil
    }

    public func prepare() async throws(Reason) {
        _ = try await checkout(config.engineCommit)
    }

    public func toolchain(for manifest: BuildManifest) async throws(Reason) -> Toolchain {
        let sdk = manifest.target.platform == .iOS ? "iphoneos" : "macosx"
        return Toolchain([
            "xcode": try await Tool.output("/usr/bin/xcodebuild", ["-version"], environment: config.environment).split(separator: "\n").joined(separator: " "),
            "metal": String(try await Tool.output("/usr/bin/xcrun", ["metal", "--version"], environment: config.environment).split(separator: "\n").first ?? ""),
            "sdk": "\(sdk) " + (try await Tool.output("/usr/bin/xcrun", ["--sdk", sdk, "--show-sdk-build-version"], environment: config.environment)),
        ])
    }

    public func describe(_ files: [URL], control: URL) async throws(Reason) -> [SourceDescription?] {
        let extractor = try await checkout(config.engineCommit).appending(path: "dm/tools/nx_extract_bin/nx_extract")
        let listing = try await Tool.output(extractor.path, [config.keys, "--contents"] + files.map(\.path) + ["--control", control.path], environment: config.environment, success: Self.someUnreadable)
        return Self.descriptions(fromContents: listing, count: files.count).enumerated().map { index, description in
            description.map { found in
                let folder = control.appending(path: "\(index)", directoryHint: .isDirectory)
                var found = found
                found.covers = Self.covers(in: folder)
                let control = Self.controlData(in: folder)
                found.displayVersion = control.flatMap(Self.displayVersion(in:))
                found.names = control.map { Dictionary(ControlTitles.read($0).map { ($0.tag, $0.title) }, uniquingKeysWith: { first, _ in first }) } ?? [:]
                return found
            }
        }
    }

    public func banner(of title: TitleID, to file: URL) async throws(Reason) -> Bool {
        try await ShopArt.fetch(title, to: file)
    }

    static func controlData(in folder: URL) -> Data? {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        return files.first { $0.lastPathComponent == "control.nacp" }.flatMap { try? Data(contentsOf: $0) }
    }

    /// The display version in a package's `control.nacp`: a NUL-padded UTF-8 field of 16 bytes at 0x3060.
    static func displayVersion(in data: Data) -> String? {
        let field = 0x3060..<0x3070
        guard data.count >= field.upperBound else { return nil }
        let bytes = data[field].prefix { $0 != 0 }
        let text = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }

    /// The icons `nx_extract --control` wrote for one package (`<title id>/icon_<language>.jpg`),
    /// by the BCP-47 tag of each language the engine names.
    static func covers(in folder: URL) -> [String: URL]? {
        guard FileManager.default.fileExists(atPath: folder.path) else { return nil }
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        return Dictionary(files.compactMap { file -> (String, URL)? in
            let name = file.deletingPathExtension().lastPathComponent
            guard file.pathExtension == "jpg", name.hasPrefix("icon_"), let tag = ControlLanguages.tags[String(name.dropFirst("icon_".count))] else { return nil }
            return (tag, file)
        }, uniquingKeysWith: { first, _ in first })
    }

    /// Reads `nx_extract --contents`: a `package <n>` line per file, then a
    /// `content <type> <title id> <version>` line per content meta in it.
    static func descriptions(fromContents listing: String, count: Int) -> [SourceDescription?] {
        var result = [SourceDescription?](repeating: nil, count: count)
        var current: Int?
        for line in listing.split(separator: "\n") {
            let fields = line.split(separator: " ")
            if fields.first == "package", fields.count >= 2, let index = Int(fields[1]), result.indices.contains(index) {
                current = index
            } else if fields.first == "content", fields.count == 4, let index = current, result[index] == nil,
                      let id = UInt64(fields[2], radix: 16), let version = Int64(fields[3]), let kind = Self.kinds[String(fields[1])] {
                result[index] = SourceDescription(title: TitleID(String(format: "%016llX", Self.application(of: id, kind: kind))), kind: kind, version: version)
            }
        }
        return result
    }

    /// nx_extract --contents exits 5 when it lists every file but some hold no game package.
    static let someUnreadable: Set<Int32> = [0, 5]

    static let kinds: [String: SourceDescription.Kind] = ["Application": .base, "Patch": .update, "AddOnContent": .dlc]

    static func application(of id: UInt64, kind: SourceDescription.Kind) -> UInt64 {
        switch kind {
        case .base: id
        case .update: id & ~0xFFF
        case .dlc: (id & ~0xFFF) - 0x1000
        }
    }

    public func plannedSteps(for manifest: BuildManifest) -> [String] {
        []
    }

    public func build(_ job: EngineJob, events: @escaping @Sendable (EngineBuildEvent) -> Void) async throws(EngineFailure) -> EngineOutput {
        let target = PlatformBuild(job.manifest.target.platform)
        let run = try await runScript(for: job, gpu: "none", target: target, events: events)
        let output = BuildOutput(folder: job.outputFolder, layout: target.layout, archives: job.outputFolder.deletingLastPathComponent().appending(path: "archives"))
        var expires: Date?
        do {
            if target.teamSigned, let signer = config.signer {
                let started = ContinuousClock.now
                events(.stepStarted(name: "sign", index: 0, count: 0))
                try await signer.sign(output.code, environment: config.environment)
                expires = try await signer.expiry(environment: config.environment)
                events(.stepEnded(StepOutcome(name: "sign", ok: true, summary: "team certificate", elapsed: ContinuousClock.now - started)))
            }
        } catch {
            throw EngineFailure(step: "sign", logTail: run.tail, reason: Reason(error))
        }
        do {
            return EngineOutput(gameBuild: try MainModule.buildID(infoPlist: job.outputFolder.appending(path: target.layout.infoPlist)), parts: try output.parts(), signatureExpires: expires)
        } catch {
            throw EngineFailure(step: "collect", logTail: run.tail, reason: Reason(error))
        }
    }

    public func remadeParts(of artifact: ArtifactManifest, at commit: String) async -> Set<ChunkRole>? {
        if artifact.engineCommit == commit { return [] }
        guard let libraries = try? NxnativeArtifact(engineData: artifact.engineData).entries.filter({ $0.path.hasPrefix("shaders/") }) else { return nil }
        if libraries.isEmpty { return [.code] }
        guard libraries.allSatisfy({ $0.path.hasPrefix(BuildOutput.nvnShaderLibraries) }),
              let made = await shaderChain.version(for: artifact.title, at: artifact.engineCommit),
              let offered = await shaderChain.version(for: artifact.title, at: commit) else { return nil }
        return made == offered ? [.code] : [.code, .shaderLibrary]
    }

    public func makesPipelines(_ artifact: ArtifactManifest) -> Bool {
        guard let built = try? NxnativeArtifact(engineData: artifact.engineData),
              let layout = BuildOutput.layouts.first(where: { layout in built.entries.contains { $0.path == layout.code } }),
              layout.pipelines != nil else { return false }
        return built.entries.contains { $0.path.hasPrefix(BuildOutput.nvnShaderLibraries) }
    }

    public func buildPipelines(_ job: EngineJob, architecture: String, events: @escaping @Sendable (EngineBuildEvent) -> Void) async throws(EngineFailure) -> EnginePart {
        let target = PlatformBuild(job.manifest.target.platform)
        if target.needsPrewarmHost { await makePrewarmHost(for: job, events: events) }
        let run = try await runScript(for: job, gpu: architecture, target: target, events: events)
        do {
            return try BuildOutput(folder: job.outputFolder, layout: target.layout, archives: job.outputFolder.deletingLastPathComponent().appending(path: "archives")).pipelines(for: architecture)
        } catch {
            throw EngineFailure(step: "pipelines", logTail: run.tail, reason: Reason(error))
        }
    }

    public func engineData(for parts: [(part: EnginePart, chunk: Chunk)]) throws(Reason) -> Data {
        try NxnativeArtifact(entries: parts.map {
            NxnativeArtifact.Entry(path: $0.part.path, chunk: $0.chunk.digest, form: $0.part.isArchive ? .archive : .file, variant: $0.part.variant)
        }).engineData()
    }

    /// An iOS archive carries the pipelines of the game's prewarm lists only when the engine checkout
    /// has the game's Mac host to capture them with; without it the device compiles them at its first
    /// start. A game without a profile of its own has no such host, and goes on without them.
    private func makePrewarmHost(for job: EngineJob, events: @escaping @Sendable (EngineBuildEvent) -> Void) async {
        let started = ContinuousClock.now
        let game = job.manifest.title.rawValue
        events(.stepStarted(name: "prewarm host", index: 0, count: 0))
        var made = false
        if let checkout = try? await checkout(job.manifest.engineCommit) {
            let log = job.workFolder.appending(path: "prewarm-host.log")
            made = (try? await Tool.execute("/usr/bin/make", ["-s", "-C", checkout.appending(path: "dm/host").path, "GAME=\(game)", "gen/\(game)/dmhost"], environment: config.environment, log: log)) != nil
        }
        events(.stepEnded(StepOutcome(name: "prewarm host", ok: true, warning: !made, summary: made ? "the game's Mac host" : "no Mac host of this game: the device compiles the prewarm pipelines", elapsed: ContinuousClock.now - started)))
    }

    private func runScript(for job: EngineJob, gpu: String, target: PlatformBuild, events: @escaping @Sendable (EngineBuildEvent) -> Void) async throws(EngineFailure) -> NSPScript.Result {
        let arguments: [String]
        let checkout: URL
        do {
            checkout = try await self.checkout(job.manifest.engineCommit)
            arguments = try self.arguments(for: job, gpu: gpu)
            if target.outputInside != nil {
                try FileManager.default.createDirectory(at: job.outputFolder, withIntermediateDirectories: true)
            }
        } catch {
            throw EngineFailure(step: "prepare", logTail: [], reason: Reason(error))
        }
        return try await NSPScript.run(python: config.python, script: checkout.appending(path: "scripts/build_ipa_from_nsp.py"), arguments: arguments, in: checkout, environment: config.environment, events: events)
    }

    func arguments(for job: EngineJob, gpu: String) throws(Reason) -> [String] {
        let target = PlatformBuild(job.manifest.target.platform)
        var arguments = [
            job.packageFolder.path,
            "--keys", config.keys,
            "--work-dir", job.workFolder.path,
            "--out", target.outputInside.map { job.outputFolder.appending(path: $0).path } ?? job.outputFolder.path,
            "--keep-extracted",
            "--gpu", gpu,
            "--no-show-fps",
            "--progress", "json",
        ] + target.arguments
        if !job.codeMods.isEmpty {
            arguments += ["--exefs-patches", job.codeMods.map(\.path).joined(separator: ":")]
        }
        if let setting = job.manifest.options.keys.sorted().first {
            throw Reason.unsupported.with(["setting": setting.rawValue])
        }
        return arguments
    }

    private func checkout(_ commit: String) async throws(Reason) -> URL {
        try await checkouts.checkout(commit)
    }
}

/// What differs between building a game for iOS and for the Mac.
struct PlatformBuild {
    var arguments: [String]
    var layout: BuildOutput.Layout
    /// The name `--out` gives inside the output folder, when the output is a bundle there rather than the folder itself.
    var outputInside: String?
    /// Whether the host signs the code with the team's certificate (iOS loads only code its app's team signed).
    var teamSigned: Bool
    /// Whether the archive needs the game's Mac host made first (a Mac app's build makes its own).
    var needsPrewarmHost: Bool

    init(_ platform: Platform) {
        switch platform {
        case .iOS:
            self.init(arguments: ["--platform", "ios-framework"], layout: BuildOutput.framework, outputInside: nil, teamSigned: true, needsPrewarmHost: true)
        case .macOS:
            self.init(arguments: ["--platform", "mac-app", "--romfs", "separate", "--shaders", "separate", "--pipelines", "separate"], layout: BuildOutput.macApp, outputInside: BuildOutput.macApp.code, teamSigned: false, needsPrewarmHost: false)
        }
    }

    private init(arguments: [String], layout: BuildOutput.Layout, outputInside: String?, teamSigned: Bool, needsPrewarmHost: Bool) {
        self.arguments = arguments
        self.layout = layout
        self.outputInside = outputInside
        self.teamSigned = teamSigned
        self.needsPrewarmHost = needsPrewarmHost
    }
}
