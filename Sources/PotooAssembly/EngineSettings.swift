import PotooInterface

enum EngineSettings {
    static let source = "engines"

    static func follow(installer: any Installer, engines: EngineRegistry, settings: any SettingsStore) -> Task<Void, Never> {
        Task {
            await register(installer: installer, engines: engines, settings: settings)
            for await _ in installer.changes() {
                await register(installer: installer, engines: engines, settings: settings)
            }
        }
    }

    static func register(installer: any Installer, engines: EngineRegistry, settings: any SettingsStore) async {
        var games: [(title: TitleID, definitions: [SettingDefinition])] = []
        for build in await installer.states().compactMap(\.current) {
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
