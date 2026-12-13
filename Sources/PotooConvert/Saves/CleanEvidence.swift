import Foundation

struct CleanEvidence: Sendable {
    var enabledCheats: [String] = []
    var masterOff = false
    var ranReceipts: [String] = []
    var cheatFilesPresent = false
    var mods: [String] = []

    static func read(files: DeviceFiles, title: String, library: OldLibrary) -> CleanEvidence {
        var evidence = CleanEvidence()
        let cheats = files.gameFolder(title).appendingPathComponent("cheats")
        for name in Files.names(in: cheats) {
            let url = cheats.appendingPathComponent(name)
            switch name {
            case ".cheats-off-\(title)": evidence.masterOff = true
            case ".cheats-stable.json", ".cheats-tripped.json", ".cheats-armed.json", ".cheats-running-\(title)": evidence.ranReceipts.append(name)
            case _ where name.hasSuffix(".enabled"):
                let keys = (Files.text(url) ?? "").split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                evidence.enabledCheats += keys.map { "\(name.dropLast(".enabled".count)): \($0)" }
            case _ where name.hasSuffix(".txt"): evidence.cheatFilesPresent = true
            default: break
            }
        }
        if files.device.kind.isMac {
            evidence.mods = library.game(title)?.mods ?? []
        } else {
            let mods = files.iosGameFolder(title).appendingPathComponent("mods")
            evidence.mods = Files.names(in: mods).filter { !$0.hasPrefix(".") && Files.isDirectory(mods.appendingPathComponent($0)) }
        }
        return evidence
    }

    var verdict: CleanVerdict {
        var proof: [String] = []
        var unknown: [String] = []
        if !enabledCheats.isEmpty && !masterOff { proof.append("cheats switched on: " + enabledCheats.joined(separator: ", ")) }
        if !ranReceipts.isEmpty { proof.append("the old app left cheat run records (" + ranReceipts.joined(separator: ", ") + ")") }
        if !enabledCheats.isEmpty && masterOff { unknown.append("cheats are switched on but the master switch is off now, and the old files do not say if they were ever used") }
        if enabledCheats.isEmpty && cheatFilesPresent && ranReceipts.isEmpty { unknown.append("cheat files are present but none is switched on, and the old files do not say if any was used") }
        if !mods.isEmpty { unknown.append("mods switched on: " + mods.joined(separator: ", ") + " (the old data does not say whether they change gameplay)") }
        if !proof.isEmpty { return CleanVerdict(status: .notClean, reasons: proof + unknown) }
        if !unknown.isEmpty { return CleanVerdict(status: .cannotTell, reasons: unknown) }
        return .clean
    }
}
