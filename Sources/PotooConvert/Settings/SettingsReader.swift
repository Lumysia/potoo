import Foundation

struct DeviceSettings: Sendable {
    var appWide: [SettingChoicePlan] = []
    var perGame: [GameSettingsPlan] = []
    var dropped: [DroppedSetting] = []
    var questions: [PlanQuestion] = []
    var launcherLists = 0
}

struct SettingsReader {
    let snapshot: Snapshot
    let catalogue: EnvCatalogue

    func read(_ input: DeviceInput) -> DeviceSettings {
        var settings = DeviceSettings()
        let isMac = input.device.kind.isMac
        appWide(input, store: isMac ? .macLauncher : .iosStandard, values: input.preferences.app, source: isMac ? "Library/Preferences/\(DevicePreferences.macLauncherDomain).plist" : "Library/Preferences/\(DevicePreferences.iosAppPrefix)*.plist", into: &settings)
        if !isMac {
            appWide(input, store: .iosShell, values: input.preferences.shell, source: "Library/Preferences/\(DevicePreferences.iosShellDomain).plist", into: &settings)
            sharedEnv(input, into: &settings)
        }
        var titles = Set(input.preferences.games.keys)
        titles.formUnion(input.library.games.filter { !$0.launchOptions.isEmpty }.map(\.titleID))
        titles.formUnion(input.scans.map(\.title))
        let gameFolders = isMac ? input.files.macSupport("nxnative") : input.files.documents.appendingPathComponent("games")
        titles.formUnion(Files.names(in: gameFolders).filter(TitleIDs.isValid).map(TitleIDs.normalized))
        for title in titles.sorted() { game(title, input, into: &settings) }
        settings.perGame.sort { $0.title < $1.title }
        return settings
    }

    private func appWide(_ input: DeviceInput, store: OldAppKeys.Store, values: [String: PlistValue], source: String, into settings: inout DeviceSettings) {
        let device = input.device.id
        for key in values.keys.sorted() {
            let value = values[key]!
            func drop(_ reason: DropReason) { settings.dropped.append(DroppedSetting(key: key, value: value.text, device: device, title: nil, reason: reason)) }
            guard let entry = OldAppKeys.role(of: key, in: store) else { drop(.notInCatalogue); continue }
            if let reason = entry.role.dropReason { drop(reason); continue }
            let shown = value.decodedJSON ?? value
            if key == "personalDefaults", let dictionary = shown.dictionary {
                let narrowed = SettingsNarrowing.narrow(dictionary.keys.sorted().map { RawChoice(key: $0, value: dictionary[$0]!, source: source + " personalDefaults") }, device: device, title: nil, list: nil, catalogue: catalogue)
                settings.appWide += narrowed.kept.map { choice in var choice = choice; choice.key = "personalDefaults." + choice.key; return choice }
                settings.dropped += narrowed.dropped
                continue
            }
            if let fallback = entry.defaultValue, Self.same(fallback, shown) { drop(.isOldDefault); continue }
            settings.appWide.append(SettingChoicePlan(key: key, value: shown, buildDefault: entry.defaultValue, device: device, source: source, label: nil, section: nil))
        }
    }

    private func sharedEnv(_ input: DeviceInput, into settings: inout DeviceSettings) {
        let file = input.files.documents.appendingPathComponent("env.txt")
        let raw = SettingsNarrowing.envLines(Files.text(file)).map { RawChoice(key: $0.key, value: .string($0.value), source: snapshot.relative(file)) }
        let narrowed = SettingsNarrowing.narrow(raw, device: input.device.id, title: nil, list: nil, catalogue: catalogue)
        settings.appWide += narrowed.kept
        settings.dropped += narrowed.dropped
    }

    private func game(_ title: String, _ input: DeviceInput, into settings: inout DeviceSettings) {
        let files = input.files
        let isMac = input.device.kind.isMac
        let device = input.device.id
        var raw: [RawChoice] = []
        var otherKeys: [(String, PlistValue)] = []
        let domain = isMac ? "Library/Preferences/\(DevicePreferences.macGamePrefix)\(title.lowercased()).plist" : "Library/Preferences/\(DevicePreferences.iosGamePrefix)\(title).plist"
        for (key, value) in (input.preferences.games[title] ?? [:]).sorted(by: { $0.key < $1.key }) {
            if key.hasPrefix("launcher.") { raw.append(RawChoice(key: String(key.dropFirst("launcher.".count)), value: value, source: domain)) } else { otherKeys.append((key, value)) }
        }
        if let game = input.library.game(title), isMac { raw += game.launchOptions.sorted(by: { $0.key < $1.key }).map { RawChoice(key: $0.key, value: .string($0.value), source: "library.json launchOptions") } }
        let envFile = files.gameFolder(title).appendingPathComponent("env.txt")
        let fromFile = SettingsNarrowing.envLines(Files.text(envFile)).map { RawChoice(key: $0.key, value: .string($0.value), source: snapshot.relative(envFile)) }
        let shadowed = Set(fromFile.map(\.key))
        raw = fromFile + raw.filter { !shadowed.contains($0.key) }
        let list = LauncherList.read(files.launcherJSON(title: title))
        if list != nil { settings.launcherLists += 1 }
        let narrowed = SettingsNarrowing.narrow(raw, device: device, title: title, list: list, catalogue: catalogue)
        var kept = narrowed.kept
        settings.dropped += narrowed.dropped
        for (key, value) in otherKeys {
            func drop(_ reason: DropReason) { settings.dropped.append(DroppedSetting(key: key, value: value.text, device: device, title: title, reason: reason)) }
            guard let entry = OldAppKeys.gameKey(key) else { drop(.notInCatalogue); continue }
            if let reason = entry.role.dropReason { drop(reason); continue }
            if let fallback = entry.defaultValue, Self.same(fallback, value) { drop(.isOldDefault); continue }
            if value.dictionary?.isEmpty == true { drop(.isOldDefault); continue }
            kept.append(SettingChoicePlan(key: key, value: value, buildDefault: entry.defaultValue, device: device, source: domain, label: nil, section: nil))
        }
        if narrowed.unverified > 0 {
            settings.questions.append(PlanQuestion(kind: .noLauncherList, person: nil, device: device, title: title, summary: "No settings list for this game on \(device): \(narrowed.unverified) kept choice(s) could not be compared with the build's defaults", details: ["copy the build's launcher.json to devices/\(device)/launcher/\(title).json"]))
        }
        if !kept.isEmpty { settings.perGame.append(GameSettingsPlan(title: title, choices: kept)) }
    }

    static func same(_ left: PlistValue, _ right: PlistValue) -> Bool {
        if let a = left.number, let b = right.number, left.string == nil, right.string == nil { return abs(a - b) < 1e-9 }
        return left == right
    }
}
