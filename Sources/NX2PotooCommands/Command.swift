import ArgumentParser
import Foundation
import NXNativeBuild
import PotooBuildFolder
import PotooBuildHost
import PotooInterface

/// The `nx2potoo` command line, a library so the Mac app can carry the same tool for its build host.
public struct NX2Potoo: AsyncParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "nx2potoo",
        abstract: "The nxnative build service for Potoo.",
        subcommands: [Import.self, Scan.self, Catalog.self, Build.self, Export.self, Jobs.self, Serve.self, Cable.self]
    )

    public init() {}

    /// Parses the process's arguments and runs the command they name.
    public static func run() async {
        await main()
    }
}

/// Where a host keeps what it is (its engine setup, its Burrow identity, its log) and where it
/// builds. A host started with `--root` keeps both in that one folder; the Potoo app's host
/// keeps the first in the app's own folder and builds where the person chose.
struct HostPlaces {
    var home: URL
    var output: URL
    var settings: LocalHostSettings?

    func host(transport: any HostTransport = PrintTransport(), pipelineArchives: Bool = false) throws -> BuildService {
        guard FolderPresence.of(output) != .disconnected else {
            throw ValidationError("the builds folder's drive isn't connected: \(output.path)")
        }
        let config = try NXNativeConfig.load(from: home)
        let builder = NXNativeBuilder(config: config, root: output)
        let offer = HostOffer(engine: NXNativeBuilder.id, engineCommit: config.engineCommit, targets: Platform.allCases.map { BuildTarget(platform: $0, minimumOS: OSVersion(26)) })
        return try BuildService(layout: HostLayout(root: output), engine: builder, transport: transport, offer: offer, pipelineArchives: pipelineArchives)
    }
}

struct HostOptions: ParsableArguments {
    @Option(help: "The host's folder: its builds, chunks, sources, database and nxnative.json.")
    var root: String?
    @Flag(help: "Be the host of the Potoo app on this Mac: its engine setup, and the game folders and builds folder chosen in the app.")
    var app = false

    func places() throws -> HostPlaces {
        if app {
            guard let settings = try LocalHostSettings.stored.read() else {
                throw ValidationError("the Potoo app hasn't set up a build host on this Mac")
            }
            return HostPlaces(home: LocalHostSettings.home, output: settings.outputFolder, settings: settings)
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
    @Argument(help: "Game packages (NSP, XCI, NSZ, XCZ), or code mod files with --code-mods.")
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
    @Option(help: "The engine commit to build with (default: the one the host offers).") var engineCommit: String?
    @Option(help: "Digest of the base game.") var base: String
    @Option(help: "Digest of the update.") var update: String?
    @Option(help: "Digests of DLC.") var dlc: [String] = []
    @Option(help: "Digests of code mods, in the order they apply.") var codeMod: [String] = []
    @Flag(help: "Build the Mac app instead of the iOS framework.") var mac = false
    @Option(help: "The asking devices' GPU architecture (MTLDevice.architecture), which their pipeline archive is made for.") var gpu = "applegpu_g17p"

    func manifest(home: URL) throws -> BuildManifest {
        BuildManifest(title: TitleID(title), engine: NXNativeBuilder.id, engineCommit: try engineCommit ?? NXNativeConfig.load(from: home).engineCommit, target: BuildTarget(platform: mac ? .macOS : .iOS, minimumOS: OSVersion(26)), base: Digest(base), update: update.map { Digest($0) }, dlc: dlc.map { Digest($0) }, codeMods: codeMod.map { Digest($0) })
    }

    func device(_ index: Int) -> DeviceInfo {
        DeviceInfo(id: DeviceID("cli-device-\(index + 1)"), deviceClass: mac ? .mac : .iPhone, os: OSVersion(26), gpuArchitecture: gpu)
    }
}

/// Runs `action` on an interrupt or a termination signal, for as long as the sources are kept.
/// The signal handlers run on Dispatch's queue, so they are formed here, outside any isolation.
func onTermination(_ action: @escaping @Sendable () async -> Void) -> [any DispatchSourceSignal] {
    [SIGINT, SIGTERM].map { number in
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number)
        source.setEventHandler { @Sendable in Task { await action() } }
        source.resume()
        return source
    }
}

/// Asks `host` for `requests` as a device would and returns once it is idle, stopping it cleanly
/// on an interrupt or a termination signal.
func serve(_ host: BuildService, _ requests: [BuildRequest]) async throws {
    let signals = onTermination { await host.stop() }
    defer { signals.forEach { $0.cancel() } }
    try await host.resume()
    for request in requests {
        try await host.receive(request, from: PersonID("cli"))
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
        let manifest = try build.manifest(home: try options.places().home)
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
        let manifest = try build.manifest(home: places.home)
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
        let chunks = HostLayout(root: places.output).chunks
        let folder = BuildFolder(url: URL(filePath: to, directoryHint: .isDirectory))
        try await host.describeControl()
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
