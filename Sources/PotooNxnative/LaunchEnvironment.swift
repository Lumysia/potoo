import Crypto
import Foundation
import PotooInterface

public struct NxnativePlaces: Sendable {
    public var root: URL

    public init(root: URL) {
        self.root = root
    }

    var sessions: URL { root.appendingPathComponent("sessions", isDirectory: true) }
    var system: URL { root.appendingPathComponent("system", isDirectory: true) }

    func title(_ title: TitleID) -> URL {
        root.appendingPathComponent("titles", isDirectory: true).appendingPathComponent(title.rawValue, isDirectory: true)
    }
}

struct GameLayout: Sendable {
    let folder: URL

    var app: URL { folder.appendingPathComponent("Game.app", isDirectory: true) }
    var framework: URL { folder.appendingPathComponent("DmGame.framework", isDirectory: true) }
    var launcher: URL { app.appendingPathComponent("Contents/MacOS/nxnative") }
    var data: URL { folder.appendingPathComponent("data", isDirectory: true) }
    var launcherList: URL {
        let framework = framework.appendingPathComponent("dm/launcher.json")
        return FileManager.default.fileExists(atPath: framework.path) ? framework : app.appendingPathComponent("Contents/Resources/dm/launcher.json")
    }

    var romfs: URL {
        let image = data.appendingPathComponent("romfs.img")
        return FileManager.default.fileExists(atPath: image.path) ? image : data.appendingPathComponent("romfs", isDirectory: true)
    }

    var shaders: URL? {
        existing(folder.appendingPathComponent("shaders", isDirectory: true))
    }

    var pipelineArchive: URL? {
        let folder = folder.appendingPathComponent("pipelines", isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.filter { !$0.hasPrefix(".") }.sorted()
        return names?.first.map { folder.appendingPathComponent($0) }
    }

    private func existing(_ url: URL) -> URL? {
        FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    var addOnContent: URL? {
        let folder = data.appendingPathComponent("aoc", isDirectory: true)
        return FileManager.default.fileExists(atPath: folder.path) ? folder : nil
    }
}

enum LaunchEnvironment {
    static func make(_ plan: SessionPlan, layout: GameLayout, settings: LauncherSettings, places: NxnativePlaces, folder: SessionFolder, deviceUID: String) -> [String: String] {
        var environment = [
            "DM_DEVICE_UID": deviceUID,
            "DM_LAUNCHER": "0",
            "DM_SAVED_CHOICES": "0",
            "DM_EVENTS": folder.events.path,
            "DM_USER": String(plan.userSlot.rawValue),
            "DM_SYSTEM_DIR": places.system.path,
            "DM_ROMFS": layout.romfs.path,
            "DM_NETWORK": plan.offline ? "off" : "lan",
        ]
        environment["DM_AOC_DIR"] = layout.addOnContent?.path
        environment["DM_MSL_DIR"] = layout.shaders?.path
        environment["DM_PSO_BUNDLE"] = layout.pipelineArchive?.path
        environment.merge(settings.environment(plan.settings)) { $1 }
        environment.merge(saves(plan, places: places, folder: folder)) { $1 }
        environment.merge(overlays(plan.overlays)) { $1 }
        environment["DM_NSA_ID"] = plan.onlineIdentity.map(networkAccount)
        return environment
    }

    static func childEnvironment(_ launch: [String: String], inheriting parent: [String: String]) -> [String: String] {
        parent.filter { !$0.key.hasPrefix("DM_") }.merging(launch) { $1 }
    }

    static func networkAccount(of person: PersonID) -> String {
        SHA256.hash(data: Data("nxnative-network-account:\(person.rawValue)".utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    private static func saves(_ plan: SessionPlan, places: NxnativePlaces, folder: SessionFolder) -> [String: String] {
        let root: URL
        switch plan.purpose {
        case .capture:
            root = folder.url.appendingPathComponent("capture", isDirectory: true)
        case .play:
            root = places.title(plan.build.title)
        }
        var environment = [
            "DM_ROOT": root.path,
            "DM_SAVE": root.appendingPathComponent("save", isDirectory: true).path,
            "DM_TEMP": root.appendingPathComponent("temp", isDirectory: true).path,
            "DM_SAVE_FIRST_FRAME": "1",
            "DM_SAVE_SYNC": "0",
        ]
        guard case .play = plan.purpose else { return environment }
        environment["DM_SAVE_SNAPSHOTS"] = folder.snapshots.path
        guard let cloud = plan.saves.cloudFolder else { return environment }
        environment["DM_SAVE_SYNC"] = cloud.path
        environment["DM_SAVE_SYNC_ONE_USER"] = "1"
        environment["DM_SAVE_SYNC_CHOICE"] = choice(plan.saves)
        return environment
    }

    private static func choice(_ saves: SavePlan) -> String {
        switch (saves.choice, saves.against) {
        case (.offline, _): "offline"
        case (.cloud, let against?): "cloud:\(against.rawValue)"
        case (.cloud, nil): "ask"
        case (.local, let against): "local:\(against?.rawValue ?? "none")"
        }
    }

    private static func overlays(_ overlays: [LaunchOverlay]) -> [String: String] {
        var environment: [String: String] = [:]
        let files = overlays.filter { $0.role == .gameFiles }.map(\.location.path)
        if !files.isEmpty { environment["DM_ROMFS_OVERLAY"] = files.joined(separator: ":") }
        environment["DM_CHEATS"] = overlays.last { $0.role == .cheats }?.location.path
        return environment
    }
}
