import ArgumentParser
import BurrowAssembly
import BurrowCore
import Foundation
import PotooBuildHost
import PotooBurrow
import PotooHostBurrow
import PotooInterface

struct Serve: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Build for the host's friends through Burrow, as a person of its own.")

    @Option(help: "The host's folder: sources, chunks, build folders, its database and nxnative.json.") var root: String?
    @Option(help: "The owner's invite link or friend code; the host asks them to be friends until they are.") var owner: String?
    @Option(help: "The host's name as its friends see it.") var name = "\(Serve.machineName) build host"
    @Option(help: "How the host reaches Burrow's servers: system (the Mac's proxy settings), none, or an http:// or socks5:// proxy.") var proxy = "system"
    @Flag(help: "Compile pipeline archives for the devices the host builds for, in the background after their builds; off, devices get none.") var pipelineArchives = false
    @Flag(help: "Serve the folder and owner the Potoo app on this Mac chose with its build host switch, logging into the folder.") var app = false

    func run() async throws {
        var owner = owner
        var pipelineArchives = pipelineArchives
        let rootPath: String
        if app {
            let settings = try JSONDecoder().decode(LocalHostSettings.self, from: Data(contentsOf: LocalHostSettings.file))
            rootPath = settings.root
            owner = settings.owner
            pipelineArchives = settings.pipelineArchives
            var folder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: settings.root, isDirectory: &folder), folder.boolValue else {
                throw ValidationError("the host folder isn't there: \(settings.root)")
            }
            let logs = URL(filePath: settings.root, directoryHint: .isDirectory).appending(path: "logs")
            try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
            let log = open(logs.appending(path: "serve.log").path, O_WRONLY | O_CREAT | O_APPEND, 0o644)
            if log >= 0 { dup2(log, STDERR_FILENO) }
        } else {
            guard let root else { throw ValidationError("--root or --app is required") }
            rootPath = root
        }
        let root = URL(filePath: rootPath, directoryHint: .isDirectory)
        let layout = HostLayout(root: root)
        let incoming = root.appending(path: BuildHostServer.incomingRoot)
        let configuration = BurrowConfiguration(
            folder: root.appending(path: "burrow"),
            secrets: .files,
            identityName: "nx2potoo",
            network: NetworkOptions(proxy: try Self.proxy(proxy)),
            fileRoots: [BurrowHostTransport.chunkRoot: layout.chunks.folder, BuildHostServer.incomingRoot: incoming]
        )
        let burrow: Burrow
        switch try await Burrow.open(configuration) {
        case .ready(let opened): burrow = opened
        case .needsSetup(let setup): burrow = try await setup.create(Profile(name: name), deviceName: ProcessInfo.processInfo.hostName).burrow
        }
        var network = await burrow.network.settings().options
        if network.proxy != configuration.network.proxy {
            network.proxy = configuration.network.proxy
            try await burrow.network.update(network)
        }
        try await burrow.data.register(DataKinds.all)
        let service = try HostOptions.host(root: rootPath, transport: BurrowHostTransport(burrow: burrow, chunks: layout.chunks.folder), pipelineArchives: pipelineArchives)
        try await service.describeControl()
        let card = HostCard(person: burrow.identity.me.description, friendCode: try await burrow.friends.friendCode().description, name: name)
        try JSONEncoder().encode(card).write(to: root.appending(path: HostCard.fileName), options: .atomic)
        FileHandle.standardError.write(Data("serving as \(card.name), friend code \(card.friendCode)\n".utf8))
        try await BuildHostServer(service: service, burrow: burrow, incoming: incoming, ownerFile: root.appending(path: "burrow/owner.json")).run(owner: owner)
    }
}

extension Serve {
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
