import Foundation

struct DevicePreferences: Sendable {
    var app: [String: PlistValue] = [:]
    var shell: [String: PlistValue] = [:]
    var games: [String: [String: PlistValue]] = [:]
    var notes: [PlanNote] = []

    static let macLauncherDomain = "io.github.lumysia.nx2apple-online"
    static let macUpstreamDomain = "org.nxnative.NSPortBuilder"
    static let iosAppPrefix = "io.github.lumysia.nx2apple-online.shell"
    static let iosShellDomain = "shell-settings"
    static let iosGamePrefix = "dev.nx2apple.shell.game."
    static let macGamePrefix = "org.nxnative."

    static func read(_ files: DeviceFiles, snapshot: Snapshot) -> DevicePreferences {
        var result = DevicePreferences()
        func load(_ url: URL) -> [String: PlistValue] {
            guard Files.exists(url) else { return [:] }
            if let values = PropertyList.read(url) { return values }
            result.notes.append(PlanNote(path: snapshot.relative(url), message: "not a readable preference file"))
            return [:]
        }
        if files.device.kind.isMac {
            result.app = load(files.macPreferences(macUpstreamDomain)).merging(load(files.macPreferences(macLauncherDomain))) { _, fork in fork }
            for name in Files.names(in: files.macPreferencesFolder) where name.hasPrefix(macGamePrefix) && name.hasSuffix(".plist") {
                let title = String(name.dropFirst(macGamePrefix.count).dropLast(6)).uppercased()
                if TitleIDs.isValid(title) { result.games[title] = load(files.macPreferencesFolder.appendingPathComponent(name)) }
            }
        } else {
            result.shell = load(files.iosPreferences(iosShellDomain))
            for name in Files.names(in: files.iosPreferencesFolder) where name.hasSuffix(".plist") {
                let domain = String(name.dropLast(6))
                if domain.hasPrefix(iosAppPrefix) {
                    result.app.merge(load(files.iosPreferencesFolder.appendingPathComponent(name))) { _, new in new }
                } else if domain.hasPrefix(iosGamePrefix) {
                    let title = String(domain.dropFirst(iosGamePrefix.count)).uppercased()
                    if TitleIDs.isValid(title) { result.games[title] = load(files.iosPreferencesFolder.appendingPathComponent(name)) }
                }
            }
        }
        return result
    }
}

enum TitleIDs {
    static func isValid(_ text: String) -> Bool {
        text.utf8.count == 16 && text.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 70) || ($0 >= 97 && $0 <= 102) }
    }

    static func normalized(_ text: String) -> String { text.uppercased() }
}
