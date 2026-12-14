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
    @Option(help: "The owner's friend code; the host sends them a friend request once.") var owner: String?
    @Option(help: "The host's name as its friends see it.") var name = "\(Serve.machineName) build host"
    @Flag(help: "Serve the folder and owner the Potoo app on this Mac chose with its build host switch, logging into the folder.") var app = false

    func run() async throws {
        var owner = owner
        let rootPath: String
        if app {
            let settings = try JSONDecoder().decode(LocalHostSettings.self, from: Data(contentsOf: LocalHostSettings.file))
            rootPath = settings.root
            owner = settings.owner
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
            fileRoots: [BurrowHostTransport.chunkRoot: layout.chunks.folder, BuildHostServer.incomingRoot: incoming]
        )
        let burrow: Burrow
        switch try await Burrow.open(configuration) {
        case .ready(let opened): burrow = opened
        case .needsSetup(let setup): burrow = try await setup.create(Profile(name: name), deviceName: ProcessInfo.processInfo.hostName).burrow
        }
        try await burrow.data.register(DataKinds.all)
        let service = try HostOptions.host(root: rootPath, transport: BurrowHostTransport(burrow: burrow, chunks: layout.chunks.folder))
        let card = HostCard(person: burrow.identity.me.description, friendCode: try await burrow.friends.friendCode().description, name: name)
        try JSONEncoder().encode(card).write(to: root.appending(path: HostCard.fileName), options: .atomic)
        FileHandle.standardError.write(Data("serving as \(card.name), friend code \(card.friendCode)\n".utf8))
        let ownerCode = try owner.map { text in
            guard let code = FriendCode(text) else { throw ValidationError("not a friend code: \(text)") }
            return code
        }
        try await BuildHostServer(service: service, burrow: burrow, incoming: incoming).run(owner: ownerCode)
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
}
