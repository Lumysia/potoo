import Foundation
import PotooInterface
import PotooKeeping

package protocol GameAppEngine: Sendable {
    var id: EngineID { get }
    var minimumOS: OSVersion { get }
    /// What it can do in any game besides what every game app can.
    var capabilities: Set<Capability> { get }
    /// Nil when its saves lie outside as nxnative's do.
    var outsideSaves: (any OutsideSaves)? { get }
    var settings: [SettingDefinition] { get }
    /// Those a running game follows.
    var liveSettings: Set<SettingID> { get }

    func capabilities(of title: TitleID) -> Set<Capability>
    /// Which games this one plays with; nil when only its own build fits.
    func sharedPlay(of build: InstalledBuild) -> SharedPlay?
    func runs(on device: DeviceClass) -> Bool
    /// The code the app itself loads, which has to be signed on this device.
    func codeInApp(of install: URL) -> URL?
    /// Gets what a game in `install` still needs of the engine, before it is placed and before each start.
    func ready(for install: URL) async throws(Reason)
    func game(in install: URL, title: URL) throws(Reason) -> any GameApp
    func home(_ name: String, title: URL) -> any GameAppHome
    func saveKinds(in install: URL) -> Set<SaveKind>
    func caches(title: URL) -> [URL]
    /// What finds the players in a room for its games.
    func onlineServices(in install: URL) -> Set<OnlineService>
    /// Gives the game that starts next the room's network.
    func join(_ room: GameRoom) throws(Reason) -> any GameAppRoom
}

extension GameAppEngine {
    package func ready(for install: URL) async throws(Reason) {}
}

package protocol GameApp: Sendable {
    var home: any GameAppHome { get }

    func canKeep(_ kinds: Set<SaveKind>) -> Bool
    func saveFolder(of part: SavePart, kinds: Set<SaveKind>, user: String) -> String
    /// `room` is the one its engine joined for it.
    func launch(_ players: [GamePlayer], in room: GameRoom?, inheriting environment: [String: String]) throws(Reason) -> GameLaunch
}

/// The room a session plays in.
package struct GameRoom: Hashable, Sendable {
    package var session: SessionID
    package var lan: LANPlan
}

/// A game's place in a room while it runs.
package protocol GameAppRoom: Sendable {
    var port: any LANPort { get }

    func end()
}

package protocol GameAppHome: Sendable {
    var name: String { get }
    var saves: URL { get }
    var previous: URL { get }
    var logs: [URL] { get }
    var firstFrame: String { get }
    var quitsWhenAsked: Bool { get }
    var keepsSavesWhole: Bool { get }

    func prepare() throws(Reason)
    func live(_ save: PlayedSave) -> URL?
    func refusedSave() -> String?
    /// Whether the game didn't start because a mod isn't made for it.
    func refusesMod() -> Bool
    func exit(of pid: Int32) -> ExitRecord?
    /// `folders` hold game files, the first winning.
    func lay(mods folders: [URL]) throws(Reason)
    func lay(cheats folder: URL?, of build: GameBuildID) throws(Reason)
    func lay(settings: [SettingID: SettingValue]) throws(Reason)
    /// Whether this game may look for the player's saves of that one.
    func looks(for title: TitleID) -> Bool
    /// Copies of the saves of games it looks for, in place of those of the last start. The game starts without them when
    /// they don't fit on the device, but never with the last player's.
    func lay(others: [TitleID: URL]) throws(Reason)
    /// Changes one of the engine's live settings for the running game.
    func change(_ setting: SettingID, to value: SettingValue) throws(Reason)
}

extension GameAppEngine {
    package var outsideSaves: (any OutsideSaves)? { nil }
    package var settings: [SettingDefinition] { [] }
    package var liveSettings: Set<SettingID> { [] }
    package func capabilities(of title: TitleID) -> Set<Capability> { capabilities }
    package func sharedPlay(of build: InstalledBuild) -> SharedPlay? { nil }
    package func runs(on device: DeviceClass) -> Bool { device == .mac }
    package func codeInApp(of install: URL) -> URL? { nil }
    package func onlineServices(in install: URL) -> Set<OnlineService> { [] }
    package func join(_ room: GameRoom) throws(Reason) -> any GameAppRoom { throw Reason.unsupported.with(["online": "room"]) }
}

extension GameAppHome {
    package func lay(mods folders: [URL]) throws(Reason) {}
    package func lay(cheats folder: URL?, of build: GameBuildID) throws(Reason) {}
    package func lay(settings: [SettingID: SettingValue]) throws(Reason) {}
    package func refusesMod() -> Bool { false }
    package func looks(for title: TitleID) -> Bool { false }
    package func lay(others: [TitleID: URL]) throws(Reason) {}
    package func change(_ setting: SettingID, to value: SettingValue) throws(Reason) {
        throw Reason.unsupported.with(["setting": setting.rawValue])
    }
}

package struct GamePlayer: Hashable, Sendable {
    package var id: String
    package var name: String
    package var isPlaying: Bool

    package static func bytes(of id: String) -> Data {
        let halves = [id.suffix(16), id.prefix(16)].map { (UInt64($0, radix: 16) ?? 0).littleEndian }
        return halves.withUnsafeBytes { Data($0) }
    }
}
