import ArgumentParser
import Foundation
import PotooBuildHost
import PotooInterface

struct Engines: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "The engines the host builds with and their versions.",
        subcommands: [List.self, Update.self, Add.self, Remove.self],
        defaultSubcommand: List.self
    )

    struct List: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "List every version, oldest first, and mark the one the host builds with.")

        @OptionGroup var options: HostOptions

        func run() async throws {
            Self.show(try await options.host().hostEngines())
        }

        static func show(_ engines: [HostEngine]) {
            for engine in engines {
                print(engine.traits.name)
                for version in engine.versions {
                    let marks = [version == engine.versions.last ? "newest" : nil, version.commit == engine.current ? "in use" : nil].compactMap(\.self)
                    print("  \(version.name)\t\(version.commit)\t\(marks.joined(separator: ", "))")
                }
            }
        }
    }

    struct Update: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Ask for the newest releases of the engines that are on and get the versions the host builds with, as a running host does by itself as often as its owner chose.")

        @OptionGroup var options: HostOptions

        func run() async throws {
            let places = try options.places(), engines = places.engines()
            try await engines.refresh(places.settings, asked: true)
            let host = try places.host(engines: engines)
            try await host.fetchEngines()
            List.show(await host.hostEngines())
        }
    }

    struct Add: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Add a commit that has been tried as the newest version. A running host offers it as soon as it has it.")

        @OptionGroup var options: HostOptions
        @Argument(help: "The engine, such as nxnative.") var engine: String
        @Argument(help: "The commit. Builds name it exactly as it is written here.") var commit: String
        @Option(help: "The upstream version the commit is made from (default: the newest version's).") var upstream: String?
        @Flag(help: "The commit is upstream's own, without changes, so its name is the upstream version alone. An engine Potoo never changes needs no saying.") var unchanged = false

        func run() async throws {
            let places = try options.places()
            guard var setup = try places.setups().first(where: { $0.builder.traits.engine.rawValue == engine }) else {
                throw ValidationError("no engine called \(engine) is set up")
            }
            let added = try setup.add(commit, upstream: upstream, isUpstream: unchanged)
            try await setup.builder.prepare(commit)
            try EngineFolder(engine: EngineID(engine), in: places.home).versions.write(setup.versions)
            print("\(added.name)\t\(added.commit)")
        }
    }

    struct Remove: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Offer a version no longer. Games built with it stay and keep playing.")

        @OptionGroup var options: HostOptions
        @Argument(help: "The engine, such as nxnative.") var engine: String
        @Argument(help: "The version's name or commit.") var version: String

        func run() async throws {
            let file = EngineFolder(engine: EngineID(engine), in: try options.places().home).versions
            var versions = try file.read() ?? []
            guard let index = versions.firstIndex(where: { $0.name == version || $0.commit == version }) else {
                throw ValidationError("\(engine) has no version \(version)")
            }
            let removed = versions.remove(at: index)
            try file.write(versions)
            print("removed \(removed.name)\t\(removed.commit)")
        }
    }
}
