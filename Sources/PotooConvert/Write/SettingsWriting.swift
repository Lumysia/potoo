import Foundation
import PotooInterface

/// The setting and value an old switch assignment stands for in the game's installed build, or
/// nil when that build doesn't offer it. The engine runtime answers, since only it knows how its
/// switches become settings.
public typealias EngineSetting = @Sendable (_ title: TitleID, _ name: String, _ value: String) async -> (setting: SettingID, value: SettingValue)?

extension ConversionWriter {
    /// Per-game choices go in at the narrowest layer that keeps what each old device did: a
    /// value every one of the person's devices with the game agreed on is the person's choice,
    /// one that differed between devices stays with this kind of device, or with this device
    /// alone when another device of the same kind chose differently.
    func writeSettings(of person: PersonPlan, on oldDevice: String, into settings: any SettingsStore, engineSetting: EngineSetting, installed: (TitleID) -> Bool, report: inout ConversionReport) async {
        let kinds = Dictionary(plan.devices.map { ($0.id, $0.kind) }, uniquingKeysWith: { first, _ in first })
        let games = Dictionary(grouping: person.settings.perGame, by: \.title).mapValues { $0.flatMap(\.choices) }
        for title in games.keys.sorted() {
            var values: [String: [String: String]] = [:]
            for choice in games[title]! { values[choice.key, default: [:]][choice.device] = choice.value.text }
            let withGame = Set(person.library.filter { $0.title == title }.flatMap(\.seenOn)).union(games[title]!.map(\.device))
            var writes: [(key: String, value: String, layer: SettingLayer)] = []
            for key in values.keys.sorted() {
                let byDevice = values[key]!
                if Set(byDevice.keys) == withGame, Set(byDevice.values).count == 1, let value = byDevice.values.first {
                    writes.append((key, value, .person))
                } else if let mine = byDevice[oldDevice] {
                    let sameKind = withGame.filter { $0 != oldDevice && kinds[$0] == kinds[oldDevice] }
                    writes.append((key, mine, sameKind.allSatisfy { byDevice[$0] == mine } ? .deviceClass : .device))
                }
            }
            guard !writes.isEmpty else { continue }
            let game = TitleID(title)
            guard installed(game) else {
                report.skipped.append("settings of \(title): not installed here; install it and run again")
                continue
            }
            for write in writes {
                let line = "\(title) \(write.key)=\(write.value)"
                guard let mapped = await engineSetting(game, write.key, write.value) else {
                    report.skipped.append("\(line): the installed build doesn't offer it")
                    continue
                }
                do {
                    try await settings.set(mapped.setting, to: mapped.value, layer: write.layer, for: game)
                    report.settings.append("\(line) (\(write.layer))")
                } catch {
                    report.skipped.append("\(line): \(error)")
                }
            }
        }
        for choice in person.settings.appWide where choice.device == oldDevice {
            report.skipped.append("app-wide \(choice.key)=\(choice.value.text): Potoo has nothing like it")
        }
    }
}
