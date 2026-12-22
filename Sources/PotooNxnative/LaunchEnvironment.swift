import Crypto
import Foundation
import PotooInterface

public struct NxnativePlaces: Sendable {
    public var root: URL
    public var caches: URL
    /// The folder games write the screenshots they take into; nil leaves them where the engine
    /// puts them by itself.
    public var screenshots: URL?

    public init(root: URL, caches: URL, screenshots: URL? = nil) {
        self.root = root
        self.caches = caches
        self.screenshots = screenshots
    }

    func cache(of title: TitleID) -> URL {
        caches.appendingPathComponent("titles", isDirectory: true).appendingPathComponent(title.rawValue, isDirectory: true)
    }

    func pipelineArchive(of title: TitleID) -> URL {
        cache(of: title).appendingPathComponent("pso_archive", isDirectory: true)
    }

    func logs(of title: TitleID) -> URL {
        cache(of: title).appendingPathComponent("logs", isDirectory: true)
    }

    var sessions: URL { root.appendingPathComponent("sessions", isDirectory: true) }
    /// Where the engine reads the files of a player's own console from.
    public var system: URL { root.appendingPathComponent("system", isDirectory: true) }

    func title(_ title: TitleID) -> URL {
        root.appendingPathComponent("titles", isDirectory: true).appendingPathComponent(title.rawValue, isDirectory: true)
    }
}

struct GameLayout: Sendable {
    let folder: URL

    var app: URL { folder.appendingPathComponent("Game.app", isDirectory: true) }
    var framework: URL { folder.appendingPathComponent("DmGame.framework", isDirectory: true) }
    /// The game's own code with the engine in it.
    var code: URL {
        let framework = framework.appendingPathComponent("DmGame")
        return FileManager.default.fileExists(atPath: framework.path) ? framework : app.appendingPathComponent("Contents/MacOS/dmhost")
    }
    /// What the game declares about itself.
    var control: URL {
        let framework = framework.appendingPathComponent("dm/control.nacp")
        return FileManager.default.fileExists(atPath: framework.path) ? framework : app.appendingPathComponent("Contents/Resources/control.nacp")
    }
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
        existing(folder.appendingPathComponent("pipelines", isDirectory: true))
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
    enum Switch: String, CaseIterable {
        case deviceUID = "DM_DEVICE_UID"
        case userUIDs = "DM_USER_UIDS"
        case launcher = "DM_LAUNCHER"
        case savedChoices = "DM_SAVED_CHOICES"
        case events = "DM_EVENTS"
        case log = "DM_LOG"
        case user = "DM_USER"
        case systemFolder = "DM_SYSTEM_DIR"
        case romfs = "DM_ROMFS"
        case network = "DM_NETWORK"
        case addOnContent = "DM_AOC_DIR"
        case shaders = "DM_MSL_DIR"
        case pipelineArchive = "DM_PSO_BUNDLE"
        case grownPipelines = "DM_PSO_ARCHIVE"
        case root = "DM_ROOT"
        case save = "DM_SAVE"
        case temporary = "DM_TEMP"
        case saveFirstFrame = "DM_SAVE_FIRST_FRAME"
        case saveSync = "DM_SAVE_SYNC"
        case saveSnapshots = "DM_SAVE_SNAPSHOTS"
        case saveSyncUsers = "DM_SAVE_SYNC_USERS"
        case saveSyncChoice = "DM_SAVE_SYNC_CHOICE"
        case saveSyncDeviceChoice = "DM_SAVE_SYNC_DEVICE_CHOICE"
        case romfsOverlay = "DM_ROMFS_OVERLAY"
        case cheats = "DM_CHEATS"
        case networkAccount = "DM_NSA_ID"
        case vlanAddress = "DM_VLAN_IP"
        case vlanRelay = "DM_VLAN_RELAY"
        case roomServer = "DM_ROOM_SERVER"
        case natCheck = "DM_ROOM_NAT"
        case natCheckSecond = "DM_ROOM_NAT_ALT"
        case roomName = "DM_ROOM_NICK"
        case picture = "DM_ROOM_PICTURE"
        case onlineFriends = "DM_ONLINE_FRIENDS"
        case control = "DM_CONTROL"
        case album = "DM_ALBUM_DIR"
        case amiiboFolder = "DM_AMIIBO_DIR"
    }

    static let owned = Set(Switch.allCases.map(\.rawValue))
    /// Every engine switch starts with it.
    static let prefix = "DM_"

    static func make(_ plan: SessionPlan, layout: GameLayout, settings: LauncherSettings, places: NxnativePlaces, folder: SessionFolder, deviceUID: String, relay: UInt16? = nil, control: String? = nil) -> [String: String] {
        var switches: [Switch: String] = [
            .deviceUID: deviceUID,
            .launcher: "0",
            .savedChoices: "0",
            .events: folder.events.path,
            .log: places.logs(of: plan.build.title).appendingPathComponent("\(plan.id.rawValue).log").path,
            .user: String(plan.userSlot.rawValue),
            .systemFolder: places.system.path,
            .romfs: layout.romfs.path,
            .network: plan.offline ? "off" : "lan",
        ]
        switches[.userUIDs] = DeviceUID.users(of: plan, device: deviceUID)
        switches[.addOnContent] = layout.addOnContent?.path
        switches[.shaders] = layout.shaders?.path
        switches[.pipelineArchive] = layout.pipelineArchive?.path
        if case .play = plan.purpose { switches[.grownPipelines] = places.pipelineArchive(of: plan.build.title).path }
        switches.merge(saves(plan, places: places, folder: folder)) { $1 }
        switches.merge(overlays(plan.overlays)) { $1 }
        switches[.networkAccount] = plan.onlineIdentity.map(networkAccount)
        if picture(of: plan) != nil { switches[.picture] = folder.picture.path }
        if hasFriendList(plan) { switches[.onlineFriends] = folder.friends.path }
        if let online = plan.online, let relay { switches.merge(room(online, relay: relay)) { $1 } }
        switches[.control] = control
        if case .play = plan.purpose { switches[.album] = places.screenshots?.path }
        let own = Dictionary(uniqueKeysWithValues: switches.map { ($0.key.rawValue, $0.value) })
        return settings.environment(plan.settings).filter { !owned.contains($0.key) }.merging(own) { $1 }
    }

    static func childEnvironment(_ launch: [String: String], inheriting parent: [String: String]) -> [String: String] {
        parent.filter { !$0.key.hasPrefix(prefix) }.merging(launch) { $1 }
    }

    static func networkAccount(of person: PersonID) -> String {
        SHA256.hash(data: Data("nxnative-network-account:\(person.rawValue)".utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// A player with an online identity, or anyone in a room, has a friend list the game reads.
    static func hasFriendList(_ plan: SessionPlan) -> Bool {
        plan.onlineIdentity != nil || plan.online != nil
    }

    /// The playing user's picture, for the game's own user picture.
    static func picture(of plan: SessionPlan) -> Data? {
        guard case .play = plan.purpose else { return nil }
        return plan.users[plan.userSlot]?.picture
    }

    private static func room(_ online: OnlineParameters, relay: UInt16) -> [Switch: String] {
        var switches: [Switch: String] = [
            .network: "vlan",
            .vlanAddress: "\(online.lan.address)/\(online.lan.prefixLength)",
            .vlanRelay: "127.0.0.1:\(relay)",
        ]
        switches[.roomServer] = online.lan.server?.description
        switches[.natCheck] = online.lan.natCheck.first?.description
        switches[.natCheckSecond] = online.lan.natCheck.dropFirst().first?.description
        switches[.networkAccount] = online.mine?.account
        switches[.roomName] = online.mine.map { FriendList.nickname($0.name) }
        return switches
    }

    private static func saves(_ plan: SessionPlan, places: NxnativePlaces, folder: SessionFolder) -> [Switch: String] {
        let root: URL
        switch plan.purpose {
        case .capture:
            root = folder.url.appendingPathComponent("capture", isDirectory: true)
        case .play:
            root = places.title(plan.build.title)
        }
        var switches: [Switch: String] = [
            .root: root.path,
            .save: root.appendingPathComponent("save", isDirectory: true).path,
            .temporary: root.appendingPathComponent("temp", isDirectory: true).path,
            .saveFirstFrame: "1",
            .saveSync: "0",
            .saveSyncUsers: SaveStems.users([:]),
        ]
        guard case .play = plan.purpose else { return switches }
        switches[.saveSnapshots] = folder.snapshots.path
        guard let cloud = plan.saves.cloud else { return switches }
        switches[.saveSync] = cloud.folder.path
        switches[.saveSyncUsers] = SaveStems.users(cloud.people)
        switches[.saveSyncChoice] = choice(plan.saves.starts[.player(plan.userSlot)])
        switches[.saveSyncDeviceChoice] = choice(plan.saves.starts[.device])
        return switches
    }

    private static func choice(_ start: SaveStart?) -> String {
        switch (start?.choice, start?.against) {
        case (.offline, _): "offline"
        case (.cloud, let against?): "cloud:\(against.rawValue)"
        case (.cloud, nil), (nil, _): "ask"
        case (.local, let against): "local:\(against?.rawValue ?? "none")"
        }
    }

    private static func overlays(_ overlays: [LaunchOverlay]) -> [Switch: String] {
        var switches: [Switch: String] = [:]
        let files = overlays.filter { $0.role == .gameFiles }.map(\.location.path)
        if !files.isEmpty { switches[.romfsOverlay] = files.joined(separator: ":") }
        switches[.cheats] = overlays.last { $0.role == .cheats }?.location.path
        switches[.amiiboFolder] = overlays.last { $0.role == .amiibo }?.location.path
        return switches
    }
}
