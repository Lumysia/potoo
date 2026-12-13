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
        var shared: [SettingDefinition] = []
        var seen: Set<SettingID> = []
        for build in await installer.states().compactMap(\.current) {
            guard let runtime = try? engines.runtime(for: build), let definitions = try? await runtime.settings(of: build) else { continue }
            for definition in definitions where !seen.contains(definition.id) && !definition.id.rawValue.contains("DM_PSO_") {
                seen.insert(definition.id)
                shared.append(definition)
            }
        }
        await settings.register(shared, from: source, for: nil)
    }
}
