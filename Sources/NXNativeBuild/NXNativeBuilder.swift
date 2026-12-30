import EngineTools
import Foundation
import PotooBuildHost
import PotooConsole
import PotooInterface
import PotooNxnative

public struct NXNativeBuilder: EngineBuilder {
    public static let id: EngineID = "nxnative"
    public let packageFormats = Set<PackageFormat>([.nsp, .xci, .nup])

    public let traits = EngineTraits(
        engine: id,
        name: "nxnative",
        targets: DeviceClass.allCases.map { EngineTarget(device: $0, minimumOS: OSVersion(26)) },
        needs: [.bcTextures],
        buildsOn: [.macOS]
    )
    let config: NXNativeConfig
    private let checkouts: EngineCheckouts
    private let shaderChain: ShaderChain
    private let xcodes: Xcodes

    public init(config: NXNativeConfig, root: URL, xcodes: Xcodes = Xcodes()) {
        self.config = config
        self.xcodes = xcodes
        let checkouts = { (folder: String) in EngineCheckouts(repository: config.repository, folder: root.appending(path: folder), holds: "scripts", environment: ToolEnvironment(path: config.path), source: config.source) }
        self.checkouts = checkouts("engines")
        shaderChain = ShaderChain(checkouts: self.checkouts, removed: checkouts("engines-removed"), config: config, file: root.appending(path: "nxnative-shaders.json"))
    }

    public func isGame(_ application: URL) -> Bool {
        MainModule.title(of: application) != nil
    }

    public func isReady(_ commit: String) -> Bool {
        checkouts.existing(commit) != nil
    }

    public func prepare(_ commit: String) async throws(Reason) {
        _ = try await checkout(commit)
    }

    public func remove(_ commit: String) async throws(Reason) {
        try await checkouts.remove(commit)
    }

    public func toolchain(for manifest: BuildManifest) async throws(Reason) -> Toolchain {
        try await XcodeFacts.toolchain(of: xcode(at: manifest.engineCommit), sdk: manifest.target.platform == .iOS ? "iphoneos" : "macosx", path: config.path)
    }

    public func compiler(at commit: String) async throws(Reason) -> Compiler? {
        try await xcode(at: commit).compiler
    }

    private func xcode(at commit: String) async throws(Reason) -> Xcode {
        let tools = try await checkout(commit).appending(path: "dm/gfx/tools").path
        let xcode = try await xcodes.pick(for: commit) { [config] xcode async throws(Reason) in
            try .read(try await Tool.output(config.python(at: commit), ["-B", "-c", Self.verdict, tools], environment: config.environment(at: commit, with: xcode.developer)))
        }
        await Log("nxnative-build").attempt("compile-libraries") { try await config.source?.toolset(at: commit).programs?.compile(environment: config.environment(at: commit, with: xcode.developer)) }
        return xcode
    }

    private static let verdict = """
    import json, sys
    sys.path.insert(0, sys.argv[1])
    import own_compilers
    print(json.dumps({'fits': not own_compilers.check_metal(), 'isTested': not own_compilers.other_metal(), 'needs': own_compilers.XCODE_VERSION}))
    """

    public func combines(_ packages: [PackageFormat], layered: Bool, at commit: String) -> Bool {
        guard packages.contains(.nup), packages.count > 1 || layered else { return true }
        return packages.allSatisfy { $0 == .nup } && checkouts.existing(commit).map(NupReader.readsSeveral) == true
    }

    public func describe(_ files: [PackageSource], at commit: String, control: URL) async throws(Reason) -> [SourceDescription?] {
        let checkout = try await checkout(commit)
        let folders = files.indices.map { control.appending(path: "\($0)", directoryHint: .isDirectory) }
        var found = [SourceDescription?](repeating: nil, count: files.count)
        let nups = files.indices.filter { files[$0].format == .nup }
        if !nups.isEmpty {
            let read = try await NupReader(python: config.python(at: commit), environment: config.environment(at: commit)).describe(nups.map { (files[$0].url, folders[$0]) }, with: checkout)
            for (index, description) in zip(nups, read) { found[index] = description }
        }
        let others = files.indices.filter { files[$0].format != .nup }
        guard !others.isEmpty else { return found }
        let extracted = control.appending(path: "nx", directoryHint: .isDirectory)
        let extractor = checkout.appending(path: "dm/tools/nx_extract_bin/nx_extract")
        let listing = try await Tool.output(extractor.path, [config.keys, "--contents"] + others.map { files[$0].url.path } + ["--control", extracted.path], environment: config.environment(at: commit), success: Self.someUnreadable)
        for (position, (index, description)) in zip(others, Self.descriptions(fromContents: listing, count: others.count)).enumerated() {
            guard var description else { continue }
            ControlFolder(extracted.appending(path: "\(position)", directoryHint: .isDirectory)).describe(&description)
            found[index] = description
        }
        return found
    }

    public func art(_ kind: ArtKind, of title: TitleID, to file: URL) async throws(Reason) -> Bool {
        try await GamePlatform.nintendoSwitch.art(kind, of: title, to: file)
    }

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

    static let someUnreadable: Set<Int32> = [0, 5]

    static let kinds: [String: SourceDescription.Kind] = ["Application": .base, "Patch": .update, "AddOnContent": .dlc]

    static func application(of id: UInt64, kind: SourceDescription.Kind) -> UInt64 {
        switch kind {
        case .base: id
        case .update: id & ~0xFFF
        case .dlc: (id & ~0xFFF) - 0x1000
        }
    }

    public func build(_ job: EngineJob, events: @escaping @Sendable (EngineBuildEvent) -> Void) async throws(EngineFailure) -> EngineOutput {
        let target = PlatformBuild(job.manifest.target.platform)
        let run = try await runScript(for: job, gpu: "none", target: target, events: events)
        await packShaders(for: job, in: job.outputFolder.appending(path: target.layout.shaders), events: events)
        let plugins = try await preparePlugins(for: job, events: events)
        let output = BuildOutput(folder: job.outputFolder, layout: target.layout, archives: job.outputFolder.deletingLastPathComponent().appending(path: "archives"))
        do {
            return EngineOutput(gameBuild: try MainModule.buildID(infoPlist: job.outputFolder.appending(path: target.layout.infoPlist)), parts: try output.parts() + plugins.map { try output.plugin($0) })
        } catch {
            throw EngineFailure(step: "collect", logTail: run.tail, reason: Reason(error))
        }
    }

    public func nextParts(after artifact: ArtifactManifest, at commit: String) async -> [NextBuild.Part]? {
        if artifact.engineCommit == commit { return NextBuild.parts(after: artifact) }
        guard let libraries = Self.shaderLibraries(of: artifact) else { return nil }
        if libraries.isEmpty { return NextBuild.parts(after: artifact, remade: [.code]) }
        guard let made = await shaderChain.version(for: artifact.title, at: artifact.engineCommit),
              let offered = await shaderChain.version(for: artifact.title, at: commit) else { return nil }
        let isRemade = made.shaders != offered.shaders
        guard offered.isPacked, isRemade || !made.isPacked else { return NextBuild.parts(after: artifact, remade: isRemade ? [.code, .shaderLibrary] : [.code]) }
        return NextBuild.parts(after: artifact, remade: [.code]).filter { $0.chunk.role != .shaderLibrary }
            + ShaderPacks.nextLibrary(after: artifact, entries: libraries, wasPacked: made.isPacked, isRemade: isRemade)
    }

    public func makesShaders(in step: String) -> Bool {
        step.hasSuffix(" shaders") || step == "shader split"
    }

    public func learn(from artifacts: [ArtifactManifest]) async throws(Reason) -> Bool {
        let games = Dictionary(grouping: artifacts.filter { Self.shaderLibraries(of: $0)?.isEmpty == false }, by: \.engineCommit)
        var isNew = false, failure: Reason?
        for (commit, artifacts) in games.sorted(by: { $0.key < $1.key }) {
            do throws(Reason) {
                if try await shaderChain.learn(Set(artifacts.map(\.title)), at: commit) { isNew = true }
            } catch {
                failure = failure ?? error
            }
        }
        if let failure, !isNew { throw failure }
        return isNew
    }

    private static func shaderLibraries(of artifact: ArtifactManifest) -> [NxnativeArtifact.Entry]? {
        guard let libraries = try? NxnativeArtifact(engineData: artifact.engineData).entries.filter({ $0.path.hasPrefix("shaders/") }),
              libraries.allSatisfy({ $0.path.hasPrefix(BuildOutput.nvnShaderLibraries) }) else { return nil }
        return libraries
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

    private func packShaders(for job: EngineJob, in folder: URL, events: @escaping @Sendable (EngineBuildEvent) -> Void) async {
        guard FileManager.default.fileExists(atPath: folder.path), let checkout = checkouts.existing(job.manifest.engineCommit), ShaderPacks.packs(checkout) else { return }
        let started = ContinuousClock.now
        events(.stepStarted(name: "pack shaders", index: 0, count: 0))
        let step: (ok: Bool, summary: String)
        do throws(Reason) {
            let said = try await ShaderPacks(python: config.python(at: job.manifest.engineCommit), environment: config.environment(at: job.manifest.engineCommit, with: job.toolchain.developer)).pack(folder, with: checkout, earlier: job.earlier, events: events)
            step = (true, said.joined(separator: "\n"))
        } catch {
            step = (false, "the library goes out as it is: \(error)")
        }
        events(.stepEnded(StepOutcome(name: "pack shaders", ok: true, warning: !step.ok, summary: step.summary, elapsed: ContinuousClock.now - started)))
    }

    private func preparePlugins(for job: EngineJob, events: @escaping @Sendable (EngineBuildEvent) -> Void) async throws(EngineFailure) -> [String] {
        let plugins: [URL]
        do {
            plugins = try codeFiles(of: job).plugins
        } catch {
            throw EngineFailure(step: "prepare mods", logTail: [], reason: error)
        }
        guard !plugins.isEmpty else { return [] }
        let started = ContinuousClock.now
        events(.stepStarted(name: "prepare mods", index: 0, count: 0))
        let log = job.workFolder.appending(path: "prepare-mods.log")
        do {
            let checkout = try await checkout(job.manifest.engineCommit)
            var folders: [String] = []
            for plugin in plugins {
                let folder = job.outputFolder.appending(path: ModCode.folder).appending(path: plugin.lastPathComponent)
                try? FileManager.default.removeItem(at: folder)
                let code = folder.appending(path: "exefs")
                try FileManager.default.createDirectory(at: code, withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: plugin, to: code.appending(path: plugin.lastPathComponent))
                folders.append(folder.path)
            }
            if job.manifest.target.platform == .macOS {
                try await Tool.execute(config.python(at: job.manifest.engineCommit), ["-B", checkout.appending(path: "scripts/prepare_mod.py").path] + folders, environment: config.environment(at: job.manifest.engineCommit, with: job.toolchain.developer), log: log)
            }
        } catch {
            let said = (try? String(contentsOf: log, encoding: .utf8))?.split(separator: "\n").suffix(20).map(String.init) ?? []
            events(.stepEnded(StepOutcome(name: "prepare mods", ok: false, warning: false, summary: said.last ?? "", elapsed: ContinuousClock.now - started)))
            throw EngineFailure(step: "prepare mods", logTail: said, reason: Task.isCancelled ? .cancelled : Reason(error))
        }
        events(.stepEnded(StepOutcome(name: "prepare mods", ok: true, warning: false, summary: plugins.map(\.lastPathComponent).joined(separator: ", "), elapsed: ContinuousClock.now - started)))
        return plugins.map(\.lastPathComponent)
    }

    func codeFiles(of job: EngineJob) throws(Reason) -> (patches: [URL], plugins: [URL]) {
        var patches: [URL] = [], plugins: [URL] = []
        for folder in job.codeMods {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            if let name = names.first(where: ModCode.isPlugin) {
                plugins.append(folder.appending(path: name))
            } else {
                patches.append(folder)
            }
        }
        plugins.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        guard Set(plugins.map(\.lastPathComponent)).count == plugins.count else {
            throw Reason.unsupported.with(["mods": "code-plugins"])
        }
        return (patches, plugins)
    }

    private func makePrewarmHost(for job: EngineJob, events: @escaping @Sendable (EngineBuildEvent) -> Void) async {
        let started = ContinuousClock.now
        let game = job.manifest.title.rawValue
        events(.stepStarted(name: "prewarm host", index: 0, count: 0))
        var made = false
        if let checkout = try? await checkout(job.manifest.engineCommit) {
            let log = job.workFolder.appending(path: "prewarm-host.log")
            made = (try? await Tool.execute("/usr/bin/make", ["-s", "-C", checkout.appending(path: "dm/host").path, "GAME=\(game)", "gen/\(game)/dmhost"], environment: config.environment(at: job.manifest.engineCommit, with: job.toolchain.developer), log: log)) != nil
        }
        events(.stepEnded(StepOutcome(name: "prewarm host", ok: true, warning: !made, summary: made ? "the game's Mac host" : "no Mac host of this game: the device compiles the prewarm pipelines", elapsed: ContinuousClock.now - started)))
    }

    private func runScript(for job: EngineJob, gpu: String, target: PlatformBuild, events: @escaping @Sendable (EngineBuildEvent) -> Void) async throws(EngineFailure) -> ScriptRun.Result {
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
        return try await ScriptRun.run(python: config.python(at: job.manifest.engineCommit), arguments: [checkout.appending(path: "scripts/build_ipa_from_nsp.py").path] + arguments, in: checkout, environment: config.environment(at: job.manifest.engineCommit, with: job.toolchain.developer), progress: NXNativeProgress(), events: events)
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
        if let cover = job.cover { arguments += ["--fallback-icon", cover.path] }
        let (patches, plugins) = try codeFiles(of: job)
        if job.manifest.target.platform == .iOS {
            for plugin in plugins { arguments += ["--code-plugin", plugin.path] }
        }
        if !patches.isEmpty {
            arguments += ["--exefs-patches", patches.map(\.path).joined(separator: ":")]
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

struct PlatformBuild {
    var arguments: [String]
    var layout: BuildOutput.Layout
    var outputInside: String?
    var needsPrewarmHost: Bool

    init(_ platform: Platform) {
        switch platform {
        case .iOS:
            self.init(arguments: ["--platform", "ios-framework"], layout: BuildOutput.framework, outputInside: nil, needsPrewarmHost: true)
        case .macOS:
            self.init(arguments: ["--platform", "mac-app", "--romfs", "separate", "--shaders", "separate", "--pipelines", "separate"], layout: BuildOutput.macApp, outputInside: BuildOutput.macApp.code, needsPrewarmHost: false)
        }
    }

    private init(arguments: [String], layout: BuildOutput.Layout, outputInside: String?, needsPrewarmHost: Bool) {
        self.arguments = arguments
        self.layout = layout
        self.outputInside = outputInside
        self.needsPrewarmHost = needsPrewarmHost
    }
}
