import Foundation

public enum PlanSummary {
    public static func render(_ plan: ConversionPlan) -> String {
        var out: [String] = []
        out.append("Conversion plan")
        out.append("")
        let missing = plan.questions.filter { $0.kind == .saveVolumeMissing }
        if !missing.isEmpty {
            out.append("Incomplete: \(missing.count) save volume(s) missing from the snapshot")
            out += missing.map { "  \($0.summary)" }
            out.append("")
        }
        out.append("Devices read")
        for device in plan.devices {
            out.append("  \(device.id) (\(device.kind.rawValue), owner \(device.owner ?? "unknown")): saves for \(device.titlesWithSaves.count) game(s), play history \(device.playHistoryFound ? "yes" : "no"), library \(device.libraryFound ? "yes" : "no"), \(device.launcherListsFound) settings list(s)")
        }
        for person in plan.people { out += render(person) }
        if !plan.unassigned.saves.isEmpty || !plan.unassigned.play.isEmpty || !plan.unassigned.settings.appWide.isEmpty || !plan.unassigned.settings.perGame.isEmpty {
            out += ["", "Not tied to any person"]
            for save in plan.unassigned.saves { out += render(save, indent: "  ") }
            for play in plan.unassigned.play { out.append("  play time on \(play.device): \(duration(play.seconds)) in \(play.titles.count) game(s), not planned") }
            if !plan.unassigned.settings.appWide.isEmpty || !plan.unassigned.settings.perGame.isEmpty { out.append("  settings: \(plan.unassigned.settings.appWide.count) app-wide and \(plan.unassigned.settings.perGame.count) game(s) of choices, not planned") }
        }
        out += ["", "Questions (\(plan.questions.count))"]
        if plan.questions.isEmpty { out.append("  none") }
        for (index, question) in plan.questions.enumerated() {
            let scope = [question.person, question.device, question.title].compactMap { $0 }.joined(separator: " / ")
            out.append("  \(index + 1). [\(question.kind.rawValue)] \(question.summary)\(scope.isEmpty ? "" : " (\(scope))")")
            out += question.details.map { "       \($0)" }
        }
        out += ["", "Hash check: \(plan.hashCheck.hashEqualsBaseline) of \(plan.hashCheck.slotsWithBaseline) synced save(s) hash exactly to their last-synced baseline"]
        if !plan.notes.isEmpty {
            out += ["", "Notes"]
            out += plan.notes.map { "  \($0.path): \($0.message)" }
        }
        return out.joined(separator: "\n") + "\n"
    }

    private static func render(_ person: PersonPlan) -> [String] {
        var out = ["", "== \(person.name) (\(person.person)) =="]
        out.append("Saves (\(person.saves.count))")
        for save in person.saves { out += render(save, indent: "  ") }
        out.append("Console user ids")
        for device in person.consoleUsers.devices {
            out.append("  \(device.device): device id \(device.high ?? "not found"), players " + (device.players.map { "slot \($0.slot) low \($0.low)" }.joined(separator: "; ").nonEmpty ?? "none"))
        }
        for shared in person.consoleUsers.sharedIDs { out.append("  shared id for \(shared.title) in cloud \(shared.cloud): \(shared.high)\(shared.low)") }
        let seconds = person.play.totals.reduce(0) { $0 + $1.seconds }
        out.append("Play time: \(person.play.sessions.count) session(s) over \(Set(person.play.sessions.map(\.day)).count) day(s), \(duration(seconds)) in total (time zone \(person.play.timeZone))")
        out.append("Settings: \(person.settings.appWide.count) app-wide choice(s), \(person.settings.perGame.reduce(0) { $0 + $1.choices.count }) per-game choice(s) in \(person.settings.perGame.count) game(s); dropped \(person.settings.dropped.count)" + dropSummary(person.settings.dropped))
        for choice in person.settings.appWide { out.append("  \(choice.device) \(choice.key) = \(choice.value.text)" + (choice.buildDefault.map { " (old default \($0.text))" } ?? "")) }
        for game in person.settings.perGame { for choice in game.choices { out.append("  \(game.title) \(choice.device) \(choice.key) = \(choice.value.text)" + (choice.buildDefault.map { " (build default \($0.text))" } ?? " (build default unknown)")) } }
        out.append("Library: \(person.library.count) title(s)")
        for title in person.library where title.customName != nil || !title.artwork.isEmpty || !title.mods.isEmpty {
            out.append("  \(title.title) \(title.customName ?? title.name)" + (title.artwork.isEmpty ? "" : ", custom artwork \(title.artwork.count)") + (title.mods.isEmpty ? "" : ", mods on: \(title.mods.joined(separator: ", "))"))
        }
        return out
    }

    private static func render(_ save: SavePlan, indent: String) -> [String] {
        var out: [String] = []
        let name = save.gameName.map { " \($0)" } ?? ""
        let player = "slot \(save.player.slot)" + (save.player.nickname.map { " \"\($0)\"" } ?? "") + " on \(save.player.device.nonEmpty ?? "the cloud")"
        guard let chosen = save.chosen else {
            return ["\(indent)\(save.title)\(name) (\(player)): no save to convert"]
        }
        out.append("\(indent)\(save.title)\(name) (\(player)): from \(chosen.origin.rawValue) \(chosen.source), newest file \(chosen.fingerprint.saved.map { ISO8601DateFormatter().string(from: $0) } ?? "unknown")" + (chosen.fingerprint.files > 0 ? ", \(chosen.fingerprint.files) file(s), \(chosen.fingerprint.bytes) bytes" : ""))
        out += save.reasons.map { "\(indent)    why: \($0)" }
        let paths = chosen.folders + (chosen.cloudFile.map { [$0] } ?? []) + chosen.siblings.map(\.path)
        out += paths.map { "\(indent)    takes \($0)" }
        out += save.alternatives.map { "\(indent)    not used: \($0.copy.origin.rawValue) \($0.copy.source) slot \($0.copy.slot) (\($0.reason))" }
        if !save.backups.isEmpty { out.append("\(indent)    kept versions: \(save.backups.count) (optional extras)") }
        return out
    }

    private static func dropSummary(_ dropped: [DroppedSetting]) -> String {
        guard !dropped.isEmpty else { return "" }
        let counts = Dictionary(grouping: dropped, by: \.reason).mapValues(\.count)
        return " (" + counts.keys.sorted { $0.rawValue < $1.rawValue }.map { "\($0.rawValue) \(counts[$0]!)" }.joined(separator: ", ") + ")"
    }

    private static func duration(_ seconds: Double) -> String {
        let whole = Int(seconds.rounded())
        return "\(whole / 3600)h \((whole % 3600) / 60)m"
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
