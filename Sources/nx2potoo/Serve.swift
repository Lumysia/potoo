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

    @OptionGroup var options: HostOptions
    @Option(help: "The owner's friend code; the host sends them a friend request once.") var owner: String?
    @Option(help: "The host's name as its friends see it.") var name = "\(ProcessInfo.processInfo.hostName) build host"

    func run() async throws {
        let root = URL(filePath: options.root, directoryHint: .isDirectory)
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
        let service = try options.host(transport: BurrowHostTransport(burrow: burrow, chunks: layout.chunks.folder))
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

/// Who the host is in Burrow, written beside its database for the owner's app on the same machine.
struct HostCard: Codable {
    static let fileName = "host-card.json"

    var person: String
    var friendCode: String
    var name: String
}
