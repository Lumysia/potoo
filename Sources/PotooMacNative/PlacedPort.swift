import Foundation
import PotooGameApps
import PotooInterface

/// A port as it lies in an installed game's folder.
struct PlacedPort: GameApp {
    let title: URL
    let port: MacNativePort
    let launcher: URL
    private let screenshots: URL?

    init(in install: URL, title: URL, screenshots: URL?) throws(Reason) {
        self.title = title
        self.screenshots = screenshots
        let folder = Self.folder(in: install), app = folder.appendingPathComponent(MacNativePort.app, isDirectory: true)
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(MacNativePort.file)) else { throw Reason.notInstalled.with(["missing": "code"]) }
        port = try Wire.decode(MacNativePort.self, from: data)
        let info = (try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
        guard let name = info?["CFBundleExecutable"] as? String, !name.contains("/") else { throw Reason.damagedFile.with(["missing": "launcher"]) }
        launcher = app.appendingPathComponent("Contents/MacOS/\(name)")
        guard FileManager.default.isExecutableFile(atPath: launcher.path) else { throw Reason.damagedFile.with(["missing": "launcher"]) }
    }

    var home: any GameAppHome { ownHome }

    private var ownHome: MacNativeHome { MacNativeHome(title: title, name: port.dataFolder) }

    func canKeep(_ kinds: Set<SaveKind>) -> Bool { port.canKeep(kinds) }

    func saveFolder(of part: SavePart, kinds: Set<SaveKind>, user: String) -> String {
        part == .device && port.separatesDeviceSave ? MacNativeHome.deviceSave : user
    }

    func launch(_ players: [GamePlayer], inheriting environment: [String: String]) throws(Reason) -> GameLaunch {
        try ownHome.write(players)
        if let screenshots { try? FileManager.default.createDirectory(at: screenshots, withIntermediateDirectories: true) }
        return GameLaunch(program: launcher, environment: GameEnvironment.make(ownHome, screenshots: screenshots, inheriting: environment))
    }

    static func folder(in install: URL) -> URL {
        install.appendingPathComponent(MacNativePort.folder, isDirectory: true)
    }
}

enum GameEnvironment {
    private static let owned = ["TOTK_", "PSV_", "MNG_", "DM_"]
    private static let languages = ["ja", "en-US", "fr", "de", "it", "es", "ko", "nl", "pt", "ru", "en-GB", "fr-CA", "es-419", "zh-Hans", "zh-Hant", "pt-BR"]

    static func make(_ home: MacNativeHome, screenshots: URL?, inheriting parent: [String: String]) -> [String: String] {
        let language = Bundle.preferredLocalizations(from: languages, forPreferences: Locale.preferredLanguages).first ?? "en-US"
        return parent.filter { name, _ in !owned.contains { name.hasPrefix($0) } }.merging([
            "HOME": home.url.path,
            "CFFIXED_USER_HOME": home.url.path,
            "MNG_HOME": home.shared.path,
            "TOTK_DEBUG_LOG": "1",
            "TOTK_CLOUD_SAVE_DIR": "0",
            "TOTK_SHADER_CONTRIB": home.contribution.path,
            "TOTK_LANG": language,
            "PSV_LANG": language,
        ]) { $1 }.merging(screenshots.map { ["TOTK_SCREENSHOT_DIR": $0.path] } ?? [:]) { $1 }
    }
}
