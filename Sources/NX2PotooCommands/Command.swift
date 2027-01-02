import ArgumentParser
import Foundation
import PotooBuildFolder
import PotooBuildHost
import PotooInterface

public struct NX2Potoo: AsyncParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "nx2potoo",
        abstract: "The nxnative build service for Potoo.",
        subcommands: [Import.self, Scan.self, Catalog.self, Build.self, Export.self, Engines.self, Jobs.self, Serve.self, Leave.self, Cable.self]
    )

    public init() {}

    public static func run() async {
        OpenFiles.allowEnough()
        await main()
    }
}

struct HostPlaces {
    var home: URL
    var output: URL
    var settings: LocalHostSettings?
    var app: HostApp?

    var identities: URL { home.appending(path: "burrow") }
    var layout: HostLayout { HostLayout(root: output, home: home) }
    var ownerFile: URL { identities.appending(path: "owner.json") }

    func setups() throws -> [EngineSetup] {
        try engines().read(settings)
    }

    func engines() -> EngineSetups {
        EngineSetups(home: home, keys: app?.consoleKeys, tools: (app ?? .potoo).tools)
    }

    func host(engines: EngineSetups? = nil, transport: any HostTransport = PrintTransport(), pipelineArchives: Bool = false) throws -> BuildService {
        guard FolderPresence.of(output) != .disconnected else {
            throw ValidationError("the builds folder's drive isn't connected: \(output.path)")
        }
        return try BuildService(layout: layout, engines: try engines?.read(settings) ?? setups(), transport: transport, pipelineArchives: pipelineArchives)
    }
}

extension HostApp: ExpressibleByArgument {}

struct HostOptions: ParsableArguments {
    @Option(help: "The host's folder: its builds, chunks, sources, database and engine setups.")
    var root: String?
    @Option(help: "Be the host of an app on this Mac, potoo or build-host: its engine setup, and the game folders and builds folder chosen in the app.")
    var app: HostApp?

    func places() throws -> HostPlaces {
        if let app {
            guard let settings = try app.settings.read() else {
                throw ValidationError("the app hasn't set up a build host on this Mac")
            }
            return HostPlaces(home: app.home, output: app.output(of: settings), settings: settings, app: app)
        }
        guard let root else { throw ValidationError("--root or --app is required") }
        let folder = URL(filePath: root, directoryHint: .isDirectory)
        return HostPlaces(home: folder, output: folder)
    }

    func host(transport: any HostTransport = PrintTransport(), pipelineArchives: Bool = false) throws -> BuildService {
        try places().host(transport: transport, pipelineArchives: pipelineArchives)
    }
}

struct Import: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Freeze game files into the host's source store and print their digests.")

    @OptionGroup var options: HostOptions
    @Flag(help: "The files are code mods, not game packages.") var codeMods = false
    @Argument(help: "Game packages (NSP, NSZ, XCI, XCZ, NUP), or code mod files with --code-mods.")
    var files: [String]

    func run() async throws {
        let host = try options.host()
        for file in files {
            let digest = codeMods ? try await host.importCodeMod(URL(filePath: file)) : try await host.importSource(URL(filePath: file))
            print("\(digest.rawValue)\t\(URL(filePath: file).lastPathComponent)")
        }
    }
}

struct Scan: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Read folders of game files where they are and print what the host found in each.")

    @OptionGroup var options: HostOptions
    @Argument(help: "Folders of game files, read with their subfolders; none with --app reads the folders chosen in the app.")
    var folders: [String] = []

    func run() async throws {
        let places = try options.places()
        let folders = folders.isEmpty ? places.settings?.gameFolders ?? [] : folders
        let reports = try await places.host().scan(folders.map { URL(filePath: $0, directoryHint: .isDirectory) })
        for report in reports {
            print("\(report.games) games in \(report.files) files\t\(report.path)")
        }
    }
}

struct Catalog: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Print the catalog message the host sends to the people it builds for.")

    @OptionGroup var options: HostOptions

    func run() async throws {
        let catalog = try await options.host().catalog()
        print(String(decoding: try catalog.encoded(), as: UTF8.self))
    }
}

struct BuildOptions: ParsableArguments {
    @Option(help: "The game's title id.") var title: String
    @Option(help: "The engine to build with (default: the host's first).") var engine: String?
    @Option(help: "The engine commit to build with, listed or not (default: the one the host builds with).") var engineCommit: String?
    @Option(help: "Digest of the base game.") var base: String
    @Option(help: "Digest of the update.") var update: String?
    @Option(help: "Digests of DLC.") var dlc: [String] = []
    @Option(help: "Digests of code mods, in the order they apply.") var codeMod: [String] = []
    @Flag(help: "Build the Mac app instead of the iOS framework.") var mac = false
    @Option(help: "The asking devices' GPU architecture (MTLDevice.architecture), which their pipeline archive is made for.") var gpu = "applegpu_g17p"

    func manifest(on host: BuildService) async throws -> BuildManifest {
        let engines = await host.hostEngines()
        guard let hosted = engine.map({ name in engines.first { $0.id.rawValue == name } }) ?? engines.first else { throw ValidationError("no such engine is set up") }
        guard let commit = engineCommit ?? hosted.current ?? hosted.versions.last?.commit else { throw ValidationError("\(hosted.traits.name) has no version yet") }
        return BuildManifest(title: TitleID(title), engine: hosted.id, engineCommit: commit, target: try hosted.traits.target(for: device(0)), base: Digest(base), update: update.map { Digest($0) }, dlc: dlc.map { Digest($0) }, codeMods: codeMod.map { Digest($0) })
    }

    func device(_ index: Int) -> DeviceInfo {
        DeviceInfo(id: DeviceRef("cli-device-\(index + 1)"), deviceClass: mac ? .mac : .iPhone, os: OSVersion(26), gpuArchitecture: gpu)
    }
}

func onTermination(_ action: @escaping @Sendable () async -> Void) -> [any DispatchSourceSignal] {
    [SIGINT, SIGTERM].map { number in
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number)
        source.setEventHandler { @Sendable in Task { await action() } }
        source.resume()
        return source
    }
}

func serve(_ host: BuildService, _ requests: [BuildRequest]) async throws {
    let signals = onTermination { await host.stop() }
    defer { signals.forEach { $0.cancel() } }
    try await host.resume()
    for request in requests {
        try await host.receive(request, from: PersonRef("cli"))
    }
    await host.waitUntilIdle()
}

struct Build: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Ask the host for a build, as a device would, and wait for the answer.")

    @OptionGroup var options: HostOptions
    @OptionGroup var build: BuildOptions
    @Option(help: "How many devices ask for the same build at once.") var requests = 1

    func run() async throws {
        let host = try options.host()
        let manifest = try await build.manifest(on: host)
        let started = ContinuousClock.now
        try await serve(host, (0..<requests).map { BuildRequest(manifest: manifest, device: build.device($0)) })
        let elapsed = ContinuousClock.now - started
        FileHandle.standardError.write(Data("done in \(elapsed.formatted(.units(allowed: [.minutes, .seconds], width: .narrow)))\n".utf8))
    }
}

struct Export: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Build as a device would, then put the build, its pipeline archive and the catalog into a build folder a device can install from.")

    @OptionGroup var options: HostOptions
    @OptionGroup var build: BuildOptions
    @Option(help: "The build folder to add the build to; made if missing.") var to: String
    @Option(help: "The host's name, as devices show it.") var name = "nx2potoo"
    @Flag(inversion: .prefixedNo, help: "Wait for the pipeline archive for --gpu and add it; without, the build goes alone and no archive is made.") var pipelines = true

    func run() async throws {
        let transport = ExportTransport()
        let places = try options.places()
        let host = try places.host(transport: transport, pipelineArchives: pipelines)
        let manifest = try await build.manifest(on: host)
        let request = BuildRequest(manifest: manifest, device: build.device(0))
        let serving = Task { try await serve(host, [request]) }
        if !pipelines {
            await transport.wait(for: BuildFinished.self) { $0.request == request.id }
            await host.stop()
        }
        try await serving.value
        guard let finished = await transport.message(BuildFinished.self, where: { $0.request == request.id }) else {
            throw Reason.cancelled
        }
        guard case .built(let artifact) = finished.result else {
            throw Reason.buildFailed.with(["result": "\(finished.result)"])
        }
        var pipelines: [Chunk] = []
        if let ready = await transport.message(PipelineReady.self, where: { $0.request == request.id }) {
            pipelines.append(ready.chunk)
        } else if let failed = await transport.message(PipelineFailed.self, where: { $0.request == request.id }) {
            FileHandle.standardError.write(Data("no pipeline archive: \(failed.reason)\n".utf8))
        }
        let chunks = places.layout.chunks
        let folder = BuildFolder(url: URL(filePath: to, directoryHint: .isDirectory))
        try await host.describeControl()
        try await host.findShopArt()
        try folder.add(BuildFolder.Build(manifest: manifest, artifact: artifact, pipelines: pipelines), host: name, catalog: try await host.catalog()) { digest throws(Reason) in
            try chunks.url(of: digest)
        }
        print(folder.url.path)
    }
}

struct Jobs: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "List the host's jobs with each step's time and reuse.")

    @OptionGroup var options: HostOptions

    func run() async throws {
        let host = try options.host()
        for job in try await host.jobs() {
            let wall = job.wall.map { String(format: "%.1f s", $0.seconds) } ?? "-"
            let cpu = job.cpu.map { String(format: "%.1f s", $0.seconds) } ?? "-"
            let memory = job.peakMemory.map { "\($0 / 1_048_576) MiB" } ?? "-"
            print("job \(job.id.rawValue) \(job.state) wall \(wall) cpu \(cpu) peak \(memory) from \(job.clonedFrom ?? "empty folder")")
            print("  manifest \(job.manifestDigest.rawValue)")
            if let key = job.buildKey { print("  build key \(key.rawValue)") }
            if let failure = job.failure {
                print("  failed at \(failure.step): \(failure.reason)")
                for line in failure.logTail.suffix(8) { print("    \(line)") }
            }
            for step in try await host.steps(of: job.id) {
                print(String(format: "  %8.1f s  %@%@  %@: %@", step.elapsed.seconds, step.ok ? "" : "FAILED ", step.warning ? "warning " : "", step.name, step.summary))
            }
        }
    }
}
