import ArgumentParser
import Foundation
import NXNativeBuild
import PotooBuildHost
import PotooInterface

@main
struct NX2Potoo: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "nx2potoo",
        abstract: "The nxnative build service for Potoo.",
        subcommands: [Import.self, Catalog.self, Build.self, Jobs.self]
    )
}

struct HostOptions: ParsableArguments {
    @Option(help: "The host's folder: sources, chunks, build folders, its database and nxnative.json.")
    var root: String

    func host(transport: any HostTransport = PrintTransport()) throws -> BuildService {
        let root = URL(filePath: root, directoryHint: .isDirectory)
        let config = try NXNativeConfig.load(from: root)
        let builder = NXNativeBuilder(config: config, root: root)
        let offer = HostOffer(engine: NXNativeBuilder.id, engineCommit: config.engineCommit, targets: Platform.allCases.map { BuildTarget(platform: $0, minimumOS: OSVersion(26)) })
        return try BuildService(layout: HostLayout(root: root), engine: builder, transport: transport, offer: offer)
    }
}

struct Import: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Freeze game files into the host's source store and print their digests.")

    @OptionGroup var options: HostOptions
    @Argument(help: "Game packages (NSP, XCI, NSZ, XCZ) or code mod files.")
    var files: [String]

    func run() async throws {
        let host = try options.host()
        for file in files {
            let digest = try await host.importSource(URL(filePath: file))
            print("\(digest.rawValue)\t\(URL(filePath: file).lastPathComponent)")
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

struct Build: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Ask the host for a build, as a device would, and wait for the answer.")

    @OptionGroup var options: HostOptions
    @Option(help: "The game's title id.") var title: String
    @Option(help: "The engine commit to build with (default: the one the host offers).") var engineCommit: String?
    @Option(help: "Digest of the base game.") var base: String
    @Option(help: "Digest of the update.") var update: String?
    @Option(help: "Digests of DLC.") var dlc: [String] = []
    @Option(help: "Digests of code mods, in the order they apply.") var codeMod: [String] = []
    @Option(help: "How many devices ask for the same build at once.") var requests = 1
    @Flag(help: "Build the Mac app instead of the iOS framework.") var mac = false
    @Option(help: "The asking devices' GPU architecture (MTLDevice.architecture), which their pipeline archive is made for.") var gpu = "applegpu_g17p"

    func run() async throws {
        let host = try options.host()
        let manifest = BuildManifest(title: TitleID(title), engine: NXNativeBuilder.id, engineCommit: try engineCommit ?? NXNativeConfig.load(from: URL(filePath: options.root, directoryHint: .isDirectory)).engineCommit, target: BuildTarget(platform: mac ? .macOS : .iOS, minimumOS: OSVersion(26)), base: Digest(base), update: update.map { Digest($0) }, dlc: dlc.map { Digest($0) }, codeMods: codeMod.map { Digest($0) })
        let started = ContinuousClock.now
        let signals = [SIGINT, SIGTERM].map { number in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number)
            source.setEventHandler { Task { await host.stop() } }
            source.resume()
            return source
        }
        defer { signals.forEach { $0.cancel() } }
        try await host.resume()
        for index in 0..<requests {
            let device = DeviceInfo(id: DeviceID("cli-device-\(index + 1)"), deviceClass: mac ? .mac : .iPhone, os: OSVersion(26), gpuArchitecture: gpu)
            try await host.receive(BuildRequest(manifest: manifest, device: device), from: PersonID("cli"))
        }
        await host.waitUntilIdle()
        let elapsed = ContinuousClock.now - started
        FileHandle.standardError.write(Data("done in \(elapsed.formatted(.units(allowed: [.minutes, .seconds], width: .narrow)))\n".utf8))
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
            for step in try await host.steps(of: job.id) {
                print(String(format: "  %8.1f s  %@%@  %@: %@", step.elapsed.seconds, step.ok ? "" : "FAILED ", step.warning ? "warning " : "", step.name, step.summary))
            }
        }
    }
}
