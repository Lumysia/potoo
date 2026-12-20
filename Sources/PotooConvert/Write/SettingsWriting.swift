import Foundation
import PotooInterface

public typealias EngineSetting = @Sendable (_ title: TitleID, _ name: String, _ value: String) async -> (setting: SettingID, value: SettingValue)?

extension ConversionWriter {
    func writeSettings(of person: PersonPlan, on oldDevice: String, into settings: any SettingsStore, engineSetting: EngineSetting, installed: (TitleID) -> Bool, report: inout ConversionReport) async {
        let kinds = Dictionary(plan.devices.map { ($0.id, $0.kind) }, uniquingKeysWith: { first, _ in first })
        let games = Dictionary(grouping: person.settings.perGame, by: \.title).mapValues { $0.flatMap(\.choices) }
        for title in games.keys.sorted() {
            var values: [String: [String: String]] = [:]
            for choice in games[title]! { values[choice.key, default: [:]][choice.device] = choice.value.text }
            let withGame = Set(person.play.totals.filter { $0.title == title }.map(\.device)).union(games[title]!.map(\.device))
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
                if let current = await settings.value(of: mapped.setting, for: game), current.layer > .recommended {
                    report.skipped.append("\(line): already chosen in Potoo")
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
