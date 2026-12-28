import Crypto
import Foundation
import PotooInterface

public struct NxnativePlaces: Sendable {
    public var root: URL
    public var caches: URL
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
    public var system: URL { root.appendingPathComponent("system", isDirectory: true) }

    func title(_ title: TitleID) -> URL {
        root.appendingPathComponent("titles", isDirectory: true).appendingPathComponent(title.rawValue, isDirectory: true)
    }
}

struct GameLayout: Sendable {
    let folder: URL

    var app: URL { folder.appendingPathComponent("Game.app", isDirectory: true) }
    var framework: URL { folder.appendingPathComponent("DmGame.framework", isDirectory: true) }
    var code: URL {
        let framework = framework.appendingPathComponent("DmGame")
        return FileManager.default.fileExists(atPath: framework.path) ? framework : app.appendingPathComponent("Contents/MacOS/dmhost")
    }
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
        case lanTunnels = "DM_LAN_TUNNELS"
        case storageCard = "DM_SDCARD"
        case codePlugins = "DM_CODE_PLUGINS"
        case networkAccount = "DM_NSA_ID"
        case vlanAddress = "DM_VLAN_IP"
        case vlanRelay = "DM_VLAN_RELAY"
        case vlanPorts = "DM_VLAN_PORTS"
        case roomServer = "DM_ROOM_SERVER"
        case natCheck = "DM_ROOM_NAT"
        case natCheckSecond = "DM_ROOM_NAT_ALT"
        case roomName = "DM_ROOM_NICK"
        case picture = "DM_ROOM_PICTURE"
        case onlineFriends = "DM_ONLINE_FRIENDS"
        case control = "DM_CONTROL"
        case album = "DM_ALBUM_DIR"
        case amiiboFolder = "DM_AMIIBO_DIR"
        case amiiboMenu = "DM_AMIIBO_INDEX"
    }

    static let owned = Set(Switch.allCases.map(\.rawValue))
    static let prefix = "DM_"

    static func make(_ plan: SessionPlan, layout: GameLayout, kinds: Set<SaveKind>, settings: LauncherSettings, places: NxnativePlaces, folder: SessionFolder, deviceUID: String, relay: UInt16? = nil, control: String? = nil, mods: ModStart? = nil) -> [String: String] {
        let mods = mods ?? ModStart(overlays: plan.overlays)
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
        switches[.grownPipelines] = places.pipelineArchive(of: plan.build.title).path
        switches.merge(saves(plan, kinds: kinds, places: places, folder: folder)) { $1 }
        switches.merge(overlays(mods.overlays)) { $1 }
        if mods.needs.wantsLAN, !mods.needs.lanTunnels.isEmpty, !plan.offline { switches[.lanTunnels] = mods.needs.lanTunnels.joined(separator: ",") }
        if mods.needs.needsStorageCard { switches[.storageCard] = storageCard(of: plan.build.title, slot: plan.userSlot, places: places).path }
        switches[.networkAccount] = plan.onlineIdentity.map(networkAccount)
        if picture(of: plan) != nil { switches[.picture] = folder.picture.path }
        if hasFriendList(plan) { switches[.onlineFriends] = folder.friends.path }
        if let online = plan.online, let relay { switches.merge(room(online, relay: relay)) { $1 } }
        switches[.control] = control
        switches[.album] = places.screenshots?.path
        if mods.pluginsOff { switches[.codePlugins] = "0" }
        var own = Dictionary(uniqueKeysWithValues: switches.map { ($0.key.rawValue, $0.value) })
        if mods.needs.keepsRunning { own[keepRunningSwitch] = "1" }
        if !mods.plugins.isEmpty { own[guestLinesSwitch] = "1" }
        return settings.environment(plan.settings).filter { !owned.contains($0.key) }.merging(own) { $1 }
    }

    static let keepRunningSwitch = "DM_FOCUS_KEEP"
    static let guestLinesSwitch = "DM_DBG"

    static func storageCard(of title: TitleID, slot: UserSlot, places: NxnativePlaces) -> URL {
        places.title(title).appendingPathComponent(slot == .primary ? "sdmc" : "sdmc\(slot.rawValue)", isDirectory: true)
    }

    static func childEnvironment(_ launch: [String: String], inheriting parent: [String: String]) -> [String: String] {
        parent.filter { !$0.key.hasPrefix(prefix) }.merging(launch) { $1 }
    }

    static func networkAccount(of person: PersonRef) -> String {
        SHA256.hash(data: Data("nxnative-network-account:\(person.rawValue)".utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    static func hasFriendList(_ plan: SessionPlan) -> Bool {
        plan.onlineIdentity != nil || plan.online != nil
    }

    static func picture(of plan: SessionPlan) -> Data? {
        plan.users[plan.userSlot]?.picture
    }

    private static func room(_ online: OnlineParameters, relay: UInt16) -> [Switch: String] {
        var switches: [Switch: String] = [
            .network: "vlan",
            .vlanAddress: "\(online.lan.address)/\(online.lan.prefixLength)",
            .vlanRelay: "127.0.0.1:\(relay)",
            .vlanPorts: "1",
        ]
        switches[.roomServer] = online.lan.server?.description
        switches[.natCheck] = online.lan.natCheck.first?.description
        switches[.natCheckSecond] = online.lan.natCheck.dropFirst().first?.description
        switches[.networkAccount] = online.mine?.account
        switches[.roomName] = online.mine.map { FriendList.nickname($0.name) }
        return switches
    }

    private static func saves(_ plan: SessionPlan, kinds: Set<SaveKind>, places: NxnativePlaces, folder: SessionFolder) -> [Switch: String] {
        let root = places.title(plan.build.title)
        var switches: [Switch: String] = [
            .root: root.path,
            .save: root.appendingPathComponent("save", isDirectory: true).path,
            .temporary: root.appendingPathComponent("temp", isDirectory: true).path,
            .saveFirstFrame: "1",
            .saveSync: "0",
            .saveSyncUsers: SaveStems.users([:]),
        ]
        switches[.saveSnapshots] = folder.snapshots.path
        guard let cloud = plan.saves.cloud else { return switches }
        guard kinds != [.device] else {
            guard let device = cloud.device else { return switches }
            switches[.saveSync] = device.folder.path
            switches[.saveSyncUsers] = SaveStems.users(cloud.people)
            switches[.saveSyncDeviceChoice] = choice(plan.saves.starts[.device])
            return switches
        }
        switches[.saveSync] = cloud.folder.path
        switches[.saveSyncUsers] = SaveStems.users(cloud.people)
        switches[.saveSyncChoice] = choice(plan.saves.starts[.player(plan.userSlot)])
        switches[.saveSyncDeviceChoice] = offline
        return switches
    }

    private static let offline = "offline"

    private static func choice(_ start: SaveStart?) -> String {
        switch (start?.choice, start?.against) {
        case (.offline, _): offline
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
        switches[.amiiboMenu] = overlays.last { $0.role == .amiiboMenu }?.location.path
        return switches
    }
}
