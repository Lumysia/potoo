import ArgumentParser
import BurrowAssembly
import BurrowCore
import Foundation
import PotooBuildHost
import PotooBurrow
import PotooCable
import PotooHostBurrow
import PotooInterface
import PotooSystem

struct Serve: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Build for the host's friends through Burrow, as a person of its own.")

    static let identityName = "nx2potoo"

    @OptionGroup var host: HostOptions
    @Option(help: "The owner's invite link or friend code; the host asks them to be friends until they are.") var owner: String?
    @Option(help: "The host's name as its friends see it.") var name = "\(Serve.machineName) build host"
    @Option(help: "How the host reaches Burrow's servers: system (the Mac's proxy settings), none, or an http:// or socks5:// proxy.") var proxy = "system"
    @Flag(help: "Compile pipeline archives for the devices the host builds for, in the background after their builds; off, devices get none.") var pipelineArchives = false
    @Option(help: "A folder of game files the host reads with its subfolders and keeps up with; repeat for more.") var games: [String] = []

    func run() async throws {
        let places = try host.places()
        var owner = owner
        var pipelineArchives = pipelineArchives
        var games = games
        var log: HostLog?
        if let settings = places.settings {
            owner = settings.owner
            pipelineArchives = settings.pipelineArchives
            games = settings.gameFolders
            let logs = places.home.appending(path: "logs")
            try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
            log = HostLog(folder: logs)
            log?.trim()
            log?.takeStandardError()
        }
        Log.send(to: StandardErrorLog())
        try FileManager.default.createDirectory(at: places.home, withIntermediateDirectories: true)
        let running = HostRunFile(home: places.home).hold(started: Date())
        let report = ReportFile(url: places.home.appending(path: HostReport.fileName))
        try await places.waitForOutput()
        let builds = await places.holdOutput(report)
        if running != nil {
            let earlier = [places.output] + (places.app.map { [$0.output(of: LocalHostSettings())] } ?? [])
            Log("host").attempt("take-in-engines") { try EngineFiles(home: places.home).takeIn(from: earlier) }
        }
        let layout = HostLayout(root: places.output)
        let incoming = places.output.appending(path: BuildHostServer.incomingRoot)
        let configuration = BurrowConfiguration(
            folder: places.identities,
            secrets: .files,
            identityName: Self.identityName,
            network: NetworkOptions(proxy: try Self.proxy(proxy)),
            fileRoots: [BurrowHostTransport.chunkRoot: layout.chunks.folder, BuildHostServer.incomingRoot: incoming]
        )
        let burrow: Burrow
        switch try await Burrow.open(configuration) {
        case .ready(let opened): burrow = opened
        case .needsSetup(let setup):
            burrow = try await setup.create(Profile(name: name), deviceName: ProcessInfo.processInfo.hostName).burrow
            try await burrow.identity.confirmRecoveryPhraseSaved()
        }
        var network = await burrow.network.settings().options
        if network.proxy != configuration.network.proxy {
            network.proxy = configuration.network.proxy
            try await burrow.network.update(network)
        }
        try await HostProfile.mark(burrow)
        try await burrow.data.register(DataKinds.all)
        let engines = places.engines()
        let service = try places.host(engines: engines, transport: BurrowHostTransport(burrow: burrow, chunks: layout.chunks.folder), pipelineArchives: pipelineArchives)
        await service.readCompilers()
        let card = HostCard(person: burrow.identity.me.description, friendCode: try await burrow.friends.friendCode().description, name: name)
        try JSONEncoder().encode(card).write(to: places.home.appending(path: HostCard.fileName), options: .atomic)
        FileHandle.standardError.write(Data("serving as \(card.name)\(places.app == nil ? ", friend code \(card.friendCode)" : "")\n".utf8))
        let server = BuildHostServer(service: service, burrow: burrow, incoming: incoming, ownerFile: places.ownerFile)
        let follower = Task { [games] in await GameFolderFollower(service: service, server: server, places: places, engines: engines, report: report, settings: places.app?.settings).run(games) }
        let engineFollower = Task { await EngineFollower(service: service, server: server, places: places, engines: engines, report: report).run() }
        let logSize = Task { [log] in await log?.keepSmall() }
        let shopArt = Task { await ShopArtFollower(service: service, server: server).run() }
        let activity = Task { await ActivityFile(server: server, service: service, home: places.home).run() }
        let cable = Task { [service] in await Self.serveCable(for: service) }
        let applications = Task { [service] in
            for await open in OpenApplications.stream() { await service.makeWay(for: open) }
        }
        let signals = onTermination { [service] in
            await service.stop()
            Foundation.exit(0)
        }
        defer {
            withExtendedLifetime((running, builds)) {}
            signals.forEach { $0.cancel() }
            applications.cancel()
            follower.cancel()
            engineFollower.cancel()
            activity.cancel()
            shopArt.cancel()
            logSize.cancel()
            cable.cancel()
        }
        try await server.run(owner: owner)
    }
}

extension Serve {
    static func serveCable(for service: BuildService) async {
        #if os(macOS)
        guard let executable = Bundle.main.executableURL else { return }
        await CableSupervisor(executable: executable, arguments: [Cable.configuration.commandName ?? "cable"]) { digest in
            try? await service.storedFile(of: digest)
        }.run()
        #endif
    }

    static var machineName: String {
        #if os(macOS)
        Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        #else
        ProcessInfo.processInfo.hostName
        #endif
    }

    static func proxy(_ text: String) throws -> Proxy {
        switch text {
        case "system": return .system
        case "none": return .none
        default:
            guard let url = URL(string: text) else { throw ValidationError("not a proxy: \(text)") }
            switch url.scheme {
            case "http": return .http(url)
            case "socks5": return .socks5(url)
            default: throw ValidationError("not a proxy: \(text)")
            }
        }
    }
}
