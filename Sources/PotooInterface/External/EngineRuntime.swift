import Foundation

/// Runs an engine's installed games on this device. Everything engine-specific (environment
/// variables, file layouts, save formats) stays behind this protocol; the app decides what to
/// offer from capabilities alone.
///
/// One runtime per engine, registered in the engine registry at startup. On iOS a session
/// turns the process into the game; on Mac it runs as a child process.
public protocol EngineRuntime: Sendable {
    var engine: EngineID { get }

    /// Lays a downloaded build's chunks out in `build.folder` as the engine loads them, once,
    /// before the installer switches to it. A chunk the engine reads as one file is a hard link
    /// to the stored chunk, which is read-only, so every byte is stored once on any volume;
    /// only what must be unpacked is written anew. The layout holds no absolute paths: the folder
    /// is renamed into place, and an iOS container moves with every app update.
    func place(_ build: InstalledBuild) async throws(Reason)

    /// Whether every file `place` links from a stored chunk is that chunk itself in
    /// `build.folder`, so the build's data is stored once. False for a layout of copies, such as
    /// one placed before placing linked or copied to another volume; the installer places it
    /// again from the stored chunks.
    func sharesStore(_ build: InstalledBuild) async -> Bool

    /// Why `build` can't launch on `device` even though it is installed (the engine or the app's
    /// interface moved on, the device isn't new enough), or nil. The one source of `InstallState.blocked`.
    func launchBlocker(of build: InstalledBuild, on device: DeviceInfo) async -> Reason?

    /// What `build` can do on `device`.
    func capabilities(of build: InstalledBuild, on device: DeviceInfo) async -> Set<Capability>

    /// The game's settings, which the runtime registers when a build is installed or updated.
    /// At launch it turns the resolved values of its own settings into what the engine reads.
    func settings(of build: InstalledBuild) async throws(Reason) -> [SettingDefinition]

    /// The kinds of save the game keeps, which its own data declares.
    func saveKinds(of build: InstalledBuild) async -> Set<SaveKind>

    /// Which games `build` plays with, which its own data declares; nil when it names none.
    func sharedPlay(of build: InstalledBuild) async -> SharedPlay?

    /// The official services `build` calls in a room, which the host's device plays. Empty for a
    /// game that only talks to the others over the virtual LAN.
    func onlineServices(of build: InstalledBuild) async -> Set<OnlineService>

    /// Compares a save on this device with its copy in `cloud`, the engine's own save sync
    /// report; without a cloud the report names only the save here. The cloud store supplies the
    /// folder and the players' identities; file names and formats stay here. While saves are
    /// provisional (see `start`), local is the save they will fall back to.
    func saveReport(of title: TitleID, part: SavePart, cloud: SaveCloudPlace?) async throws(Reason) -> SaveReport

    /// Unpacks the cloud copy of a save into `folder`, so the save a session is about to replace
    /// is kept as a snapshot the player can get back. Throws `cloudChanged` when what came out
    /// isn't the version `digest` names.
    func exportCloudSave(of title: TitleID, part: SavePart, cloud: SaveCloudPlace, expecting digest: Digest, to folder: URL) async throws(Reason)

    /// Copies a save on this device into `folder` while no session runs, so a local copy that
    /// taking the cloud's replaces is kept as a snapshot too.
    func exportLocalSave(of title: TitleID, part: SavePart, to folder: URL) async throws(Reason)

    /// The account the engine's games sign in with online under `identity`: the same for one
    /// identity on every device, so friends' games know each other from room to room. It goes into
    /// the seat table, so the game, the room server and the other seats all see this one.
    func onlineAccount(for identity: PersonRef) async -> String

    /// Sends a save on this device to its copy in `cloud` when no session ends to do it:
    /// one a restore or a conversion put in place. It follows the rules of `start`: only the cloud
    /// version the engine last saw is replaced, in one cloud operation, and a session's
    /// provisional save is never sent. Where the engine has synced this save with another place
    /// until now, the version it replaces is `known`, which the save follows; nil when the cloud has
    /// none. Returns whether the cloud holds the save afterwards; false leaves it for the next
    /// start. `busy` while a session of the game runs.
    func sendSave(of title: TitleID, part: SavePart, cloud: SaveCloudPlace, over known: Digest?) async throws(Reason) -> Bool

    /// Copies one commit of a save into `folder`, also while a session runs, so a
    /// later commit landing meanwhile can't be filed under this one. `notFound` once the engine
    /// no longer keeps that commit.
    func snapshotSave(of title: TitleID, part: SavePart, commit: Int, to folder: URL) async throws(Reason)

    /// Sets this device's engine identity to one carried over from an older install of the same
    /// engine, an opaque value only that engine's conversion produces, so saves that name the
    /// device keep working. Throws `malformed` for a value the engine can't use and `busy` while a
    /// session runs.
    func adoptDeviceIdentity(_ identity: String) async throws(Reason)

    /// Replaces a save with a folder `snapshotSave` made, and returns the save as it is now. A
    /// folder that can't be read whole replaces nothing, and cut short at any moment the save is
    /// the one before or the new one, whole.
    /// Throws `busy` while a session of the game runs.
    func restoreSave(of title: TitleID, part: SavePart, from folder: URL) async throws(Reason) -> SaveVersion

    /// Removes a save from this device with everything the engine kept beside it. Its cloud copy
    /// stays. Throws `busy` while a session of the game runs.
    func eraseSave(of title: TitleID, part: SavePart) async throws(Reason)

    /// Puts the device save kept for `person` in place, nil being the one players without an
    /// identity share, and keeps the one that was there for whoever had it. A save from before
    /// each had their own is `first`'s. Cut short at any moment, the next call goes on.
    /// Throws `busy` when it has to change one while a session of the game runs.
    func holdDeviceSave(of title: TitleID, for person: PersonRef?, first: PersonRef?) async throws(Reason)

    /// Gives the saves on this device each a place of their own when the first slot's still holds
    /// both, copying and never changing what is there. Doing it again changes nothing. Returns
    /// what the first slot's place holds, nil when it holds no save.
    func separateSaves(of build: InstalledBuild) async throws(Reason) -> JointSave?

    /// Splits a kept copy from before saves were separate into a folder per kind inside
    /// `target`, named by the kind, each as `snapshotSave` makes them. Nil when the copy holds no save.
    func separateCopy(_ folder: URL, of build: InstalledBuild, into target: URL) async throws(Reason) -> JointSave?

    /// Puts what the cloud folder from before saves were separate holds into `cloud`, under the
    /// person in `slot` and the device. Only a save the cloud has no copy of is written, and the
    /// old folder is never changed. Returns what it holds, nil when it holds no save.
    func separateCloudSave(of build: InstalledBuild, from folder: URL, slot: UserSlot, into cloud: SaveCloudPlace) async throws(Reason) -> JointSave?

    /// Copies the device's save in `folder`, from before it had an owner, to the device's place in
    /// `cloud`. Nothing is written over a save already there, and the old one is never changed.
    func claimDeviceSave(of title: TitleID, from folder: URL, into cloud: SaveCloudPlace) async throws(Reason)

    /// Copies the save `digest` from `old` to `new`, never changing `old` or the save on this
    /// device. It replaces the version `known`, or takes an empty place when that is nil. Returns
    /// false when `new` holds something else, and throws when `old` does; neither writes anything.
    func bringSave(_ digest: Digest, of title: TitleID, part: SavePart, from old: SaveCloudPlace, to new: SaveCloudPlace, over known: Digest?) async throws(Reason) -> Bool

    /// The game saves in `source`, a folder of files brought from elsewhere, each staged in a new
    /// folder inside `staging` as `restoreSave` takes it. Only a save's committed copy is taken,
    /// never one half written. `title` is the game when the files don't name it. Empty when the
    /// folder holds no save the engine can read.
    func findSaves(in source: URL, of title: TitleID?, staging: URL) async throws(Reason) -> [FoundSave]

    /// Lays a game's saves out in `folder` for a file the player takes away, so that `findSaves`
    /// finds each again as the save it was, with its game, its player and its console user.
    /// `copies` holds a folder `snapshotSave` or `exportLocalSave` made for each of them.
    func layOutSaves(_ copies: SaveCopies, in folder: URL) async throws(Reason)

    /// Whether the engine can keep saves in a folder the player picked, tried with files of its own
    /// that are gone again afterwards; throws `saveFolderUnfit` when not.
    func tryOut(_ folder: URL) async throws(Reason)

    /// Whether a mod that has run here still keeps something on the game's storage card that the
    /// save of the player in `slot` belongs with, so that save is not replaced meanwhile.
    func holdsSave(of title: TitleID, slot: UserSlot) async -> Bool

    /// Starts a session. Returns once the session exists; its events tell the rest.
    ///
    /// Save rules every runtime keeps:
    /// - It throws `cloudChanged` when the cloud copy of a save the plan syncs is no longer the
    ///   one its start was decided against, and never takes cloud bytes or replaces a cloud copy
    ///   other than that one.
    /// - An upload replaces only the cloud version the engine last saw, checked and written as one
    ///   cloud operation.
    /// - No upload happens before the session's first frame. Saves committed before it are
    ///   provisional: if no first frame follows, the next start puts back the save from before the
    ///   first of them, so a build that never ran leaves no migrated save behind.
    func start(_ plan: SessionPlan) async throws(Reason) -> any EngineSession

    /// Sessions that started but were never settled: the events file and heartbeat left by a
    /// session the system killed, or one that ended while the app wasn't listening. Sessions
    /// still running are not among them.
    func unsettledSessions() async -> [SessionEvidence]

    /// Every session running now, including ones this run of the app started, with its evidence
    /// so far: the play module follows again the ones it doesn't already follow (a game on Mac
    /// outlives an app crash), and the installer keeps every build they run.
    func runningSessions() async -> [RunningSession]

    /// Bytes the engine keeps for a game outside its install, such as pipelines built during
    /// play, which the player may clear when space runs short; 0 when there are none.
    func cacheBytes(of title: TitleID) async -> Int64

    /// Clears that cache; the engine rebuilds what it needs. Throws `busy` while a session of
    /// the game runs. Saves are never touched.
    func clearCache(of title: TitleID) async throws(Reason)

    /// Drops a session's evidence once it is settled, so it is settled only once.
    func forget(_ session: SessionID) async
}

/// The live connection to one running session, valid until it ends. On iOS it is an
/// in-process call; on Mac a local connection to the game process.
public protocol EngineSession: Sendable {
    var id: SessionID { get }

    /// A new stream of the session's events. It first replays every event so far, in
    /// order (started, playable, each save commit, ended), then continues live, so a subscriber that
    /// came late misses no commit; consumers deduplicate commits by session, part and number.
    /// The stream finishes after `ended`, or without it when the process died (the system killed
    /// the game); such a session is settled later from `EngineRuntime.unsettledSessions()`.
    func events() -> AsyncStream<EngineEvent>

    /// Each time the player asks for the in-game overlay from inside the game (on iPhone and iPad,
    /// the touch controls' menu button). Only requests made while subscribed arrive.
    func overlayRequests() -> AsyncStream<Void>

    /// The session's side of its room's virtual LAN; nil when it plays in no room.
    func lan() async -> (any LANPort)?

    /// Sends a seat table, an overlay change, a setting change or a stop request into
    /// the session. A setting the session can't change live is refused with `unsupported`.
    func send(_ command: EngineCommand) async throws(Reason)

    /// Throws why `share` can't hand anything over, without starting to. It may ask the player
    /// for a permission.
    func checkSharing() async throws(Reason)

    /// Hands the game's picture and sound to `tap` from now on, instead of to the one before; nil
    /// ends it. Once this returns, the tap before is never called again. `unsupported` where the
    /// engine can't, `engineTooOldToShare` where a newer build of the game can.
    func share(with tap: (any GameTap)?, at size: GamePictureSize) async throws(Reason)

    /// The engine settings this session can change while it runs, so the in-game menu offers
    /// only those. Empty where the engine can change none mid-game.
    func liveSettings() async -> Set<SettingID>

    /// The running game's value search; nil when its engine has none.
    func valueSearch() async -> (any ValueSearch)?

    /// The mods whose code the session is running without: the build doesn't carry it, or it
    /// hasn't said it started. Asked once the game is playable.
    func modsNotStarted() async -> [WorkshopEntryID]
}

/// A registered engine.
public struct EngineDescriptor: Registrable {
    public var id: EngineID
    public var name: String
    public var runtime: any EngineRuntime
    /// The kinds of mods the engine can use, known before a game is built with it.
    public var mods: Set<Capability>
    /// The platforms whose games' saves it looks after while a game has no build on this device.
    public var savesOf: Set<GamePlatformID>

    public init(id: EngineID, name: String, runtime: any EngineRuntime, mods: Set<Capability> = [.resourceMods, .codeMods, .codePlugins], savesOf: Set<GamePlatformID> = []) {
        self.id = id
        self.name = name
        self.runtime = runtime
        self.mods = mods
        self.savesOf = savesOf
    }

    public func uses(_ kind: WorkshopKind) -> Bool { kind.needs.isSubset(of: mods) }

    public var key: EngineID { id }
}

/// The engines this app can run; adding an engine is registering it.
public typealias EngineRegistry = Registry<EngineDescriptor>

extension Registry where Entry == EngineDescriptor {
    /// The runtime for a build, or the reason there is none.
    public func runtime(for build: InstalledBuild) throws(Reason) -> any EngineRuntime {
        guard let descriptor = self[build.engine] else { throw Reason.unknownEngine.with(["engine": build.engine.rawValue]) }
        return descriptor.runtime
    }

    /// The runtime that looks after the saves of a game with no build on this device. A platform
    /// this version doesn't know has none: its saves are never handed to another platform's engine.
    public func runtime(forSavesOf title: TitleID, among platforms: GamePlatforms) throws(Reason) -> any EngineRuntime {
        guard let platform = platforms.platform(of: title), let descriptor = all.first(where: { $0.savesOf.contains(platform.id) }) else {
            throw Reason.unknownEngine.with(["title": title.rawValue])
        }
        return descriptor.runtime
    }
}

extension Registry where Entry == EngineDescriptor {
    /// The runtimes that look after some platform's saves, to look for saves whose game nobody named.
    public func saveKeepers(among platforms: GamePlatforms) -> [any EngineRuntime] {
        all.filter { engine in platforms.all.contains { engine.savesOf.contains($0.id) } }.map(\.runtime)
    }
}

/// A session still running from an earlier run of the app.
public struct RunningSession: Sendable {
    public var evidence: SessionEvidence
    public var session: any EngineSession

    public init(evidence: SessionEvidence, session: any EngineSession) {
        self.evidence = evidence
        self.session = session
    }
}
