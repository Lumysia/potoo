import PotooInterface

enum EngineSettings {
    static let source = "engines"

    static func follow(installer: any Installer, engines: EngineRegistry, settings: any SettingsStore) -> Task<Void, Never> {
        Task {
            let changes = installer.changes()
            var registered = await installedBuilds(of: installer)
            await register(registered, engines: engines, settings: settings)
            for await _ in changes {
                let builds = await installedBuilds(of: installer)
                guard builds != registered else { continue }
                registered = builds
                await register(builds, engines: engines, settings: settings)
            }
        }
    }

    static func register(installer: any Installer, engines: EngineRegistry, settings: any SettingsStore) async {
        await register(installedBuilds(of: installer), engines: engines, settings: settings)
    }

    private static func installedBuilds(of installer: any Installer) async -> [InstalledBuild] {
        await installer.states().compactMap(\.current)
    }

    private static func register(_ builds: [InstalledBuild], engines: EngineRegistry, settings: any SettingsStore) async {
        var games: [(title: TitleID, definitions: [SettingDefinition])] = []
        for build in builds {
            guard let runtime = try? engines.runtime(for: build), let definitions = try? await runtime.settings(of: build) else { continue }
            games.append((build.artifact.title, definitions))
        }
        await settings.register(registrations(of: games), from: source)
    }

    static func registrations(of games: [(title: TitleID, definitions: [SettingDefinition])]) -> [TitleID?: [SettingDefinition]] {
        var registrations: [TitleID?: [SettingDefinition]] = [nil: shared(games.flatMap(\.definitions))]
        for game in games { registrations[game.title] = game.definitions }
        return registrations
    }

    private static func shared(_ definitions: [SettingDefinition]) -> [SettingDefinition] {
        let offered = Dictionary(grouping: definitions, by: \.id)
        var seen: Set<SettingID> = []
        return definitions.map(\.id).filter { seen.insert($0).inserted }.compactMap { id in
            let candidates = offered[id] ?? []
            let games = Dictionary(grouping: candidates, by: \.defaultValue).mapValues(\.count)
            let most = games.values.max()
            return candidates.first { games[$0.defaultValue] == most }
        }
    }
}
