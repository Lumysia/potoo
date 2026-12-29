import ArgumentParser
import BurrowAssembly
import BurrowCore
import Foundation
import PotooHostBurrow
import PotooInterface
import PotooSystem

struct Leave: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Tell everyone who uses a stopped host that it is gone, before its folder is deleted.")

    @OptionGroup var host: HostOptions
    @Option(help: "How many seconds to keep trying to reach them.") var wait = 10

    func run() async throws {
        let places = try host.places()
        guard FileManager.default.fileExists(atPath: places.identities.appending(path: Serve.identityName).path) else { return }
        guard let hold = HostRunFile(home: places.home).hold(started: Date()) else { throw ValidationError("the host is still running") }
        defer { withExtendedLifetime(hold) {} }
        let configuration = BurrowConfiguration(folder: places.identities, secrets: .files, identityName: Serve.identityName)
        guard case .ready(let burrow) = try await Burrow.open(configuration) else { return }
        let told = await HostFarewell(burrow: burrow).say()
        BuildHostServer.log("\(told) people told that this host is gone")
        if told > 0 { try? await Task.sleep(for: .seconds(wait)) }
        await burrow.close()
    }
}
