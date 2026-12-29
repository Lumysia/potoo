import Foundation

/// How this device gets into someone else's room.
public enum RoomEntry: Hashable, Sendable {
    /// A friend room, by a pass from an invite, a friend's status or a link.
    case pass(RoomPass)
    /// A public room from a listing. `consented` records that the player read and accepted
    /// what playing with strangers reveals; without it the join is refused.
    case publicRoom(PublicRoomListing, consented: Bool)
}

/// One request to start a game. Every entry point (library, invite card, notification,
/// shortcut, room restart) makes one of these and goes through `PlaySessions.start`; the
/// player who plays is the one whose sessions these are.
public struct LaunchRequest: Hashable, Sendable {
    public var title: TitleID
    /// The room to play in, where this device already has a seat.
    public var room: RoomRef?
    /// Play Offline: no internet and no local wireless for this session.
    public var offline: Bool

    public init(title: TitleID, room: RoomRef? = nil, offline: Bool = false) {
        self.title = title
        self.room = room
        self.offline = offline
    }
}

/// What the one Play button does for a game, the same from every entry point (cover, menu,
/// controller, settings page). A room the player sits in has its own Start.
public enum PlayAction: Hashable, Sendable {
    /// No Play button, for this reason.
    case unavailable(Reason)
    /// The game can't play with others on this device: start at once.
    case start(LaunchRequest)
    /// Open the Play panel: Play Together or Play Offline.
    case choose(PlayOptions)

    /// The one place the decision is made.
    public static func decide(_ title: TitleID, launch: Availability, capabilities: Set<Capability>, onlineIdentity: PersonRef?) -> PlayAction {
        if case .unavailable(let reason) = launch { return .unavailable(reason) }
        guard !capabilities.isDisjoint(with: [.onlineRooms, .localWireless]) else { return .start(LaunchRequest(title: title)) }
        let services = capabilities.contains(.onlineRooms) ? OnlineService.official : []
        return .choose(PlayOptions(offline: LaunchRequest(title: title, offline: true), together: onlineIdentity == nil ? .unavailable(.noOnlineIdentity) : .available, services: services))
    }
}

/// The Play panel's two choices.
public struct PlayOptions: Hashable, Sendable {
    /// Starts with the network fully off, like airplane mode.
    public var offline: LaunchRequest
    /// Whether rooms can be opened or joined; without an online identity the panel offers to create one.
    public var together: Availability
    /// The official services a room for this game plays on its host.
    public var services: Set<OnlineService>

    public init(offline: LaunchRequest, together: Availability, services: Set<OnlineService> = []) {
        self.offline = offline
        self.together = together
        self.services = services
    }
}

/// A question about saves that only the player can answer before launch.
public enum SaveQuestion: Hashable, Sendable {
    /// The save forked: the heads are the lines of play (each says the device it came from), local
    /// and cloud are the copies this device can offer, either of which may be missing, and
    /// `against` is the cloud's save, also when it is older and not on offer.
    case fork(heads: [SaveLineageEntry], local: SaveVersion?, cloud: SaveVersion?, against: Digest?)
    /// Another device made a newer save than this device and the cloud have: wait for it, or play
    /// offline. `newest` is the history's entry for that save, nil while the history hasn't
    /// arrived either; it says which device holds the save and when it was made.
    case cloudBehind(newest: SaveLineageEntry?, cloud: SaveVersion?)
    /// The cloud holds a save whose history hasn't arrived yet: wait for it, or choose between it
    /// and the line of play this device knows (`heads`).
    case cloudUnknown(heads: [SaveLineageEntry], local: SaveVersion?, cloud: SaveVersion)
    case cloudUnavailable(Reason)

    /// The lines of play whose save is on another device only, so an answer can't settle them.
    public var missing: [SaveLineageEntry] {
        switch self {
        case .fork(let heads, let local, let cloud, _): Self.missing(heads, from: [local, cloud])
        case .cloudUnknown(let heads, let local, let cloud): Self.missing(heads, from: [local, cloud])
        case .cloudBehind, .cloudUnavailable: []
        }
    }

    /// The newest save the question says hasn't arrived.
    public var awaited: SaveLineageEntry? {
        if case .cloudBehind(let newest, _) = self { newest } else { Self.newest(missing) }
    }

    /// The question between the copies here for lines of play that went apart. A copy another line
    /// went on from is only on offer when every line's save is here.
    public static func between(_ local: SaveVersion?, _ cloud: SaveVersion?, heads: [SaveLineageEntry], in lineage: SaveLineage) -> SaveQuestion {
        let missing = missing(heads, from: [local, cloud])
        func offered(_ copy: SaveVersion?) -> SaveVersion? {
            guard let copy, missing.isEmpty || !lineage.knows(copy.digest) || heads.contains(where: { $0.digest == copy.digest }) else { return nil }
            return copy
        }
        let mine = offered(local), theirs = local?.digest == cloud?.digest ? nil : offered(cloud)
        guard mine != nil || theirs != nil else { return .cloudBehind(newest: newest(missing), cloud: cloud) }
        return .fork(heads: heads, local: mine, cloud: theirs, against: cloud?.digest)
    }

    private static func newest(_ entries: [SaveLineageEntry]) -> SaveLineageEntry? {
        entries.max { ($0.at, $0.id) < ($1.at, $1.id) }
    }

    private static func missing(_ heads: [SaveLineageEntry], from copies: [SaveVersion?]) -> [SaveLineageEntry] {
        let here = Set(copies.compactMap { $0?.digest })
        return heads.filter { !here.contains($0.digest) }
    }

    /// The decision an answer makes. Choosing a copy settles the heads whose saves are here and
    /// leaves the others open; playing offline does neither.
    public func decision(_ answer: SaveChoice) -> SaveDecision {
        switch self {
        case .fork(let heads, let local, let cloud, let against):
            chosen(answer, answer == .cloud ? cloud?.digest : local?.digest, of: heads, against: against)
        case .cloudUnknown(let heads, let local, let cloud):
            chosen(answer, answer == .cloud ? cloud.digest : local?.digest, of: heads, against: cloud.digest)
        case .cloudBehind(_, let cloud):
            SaveDecision(choice: answer, against: cloud?.digest)
        case .cloudUnavailable:
            SaveDecision(choice: answer)
        }
    }

    private func chosen(_ answer: SaveChoice, _ digest: Digest?, of heads: [SaveLineageEntry], against: Digest?) -> SaveDecision {
        guard answer != .offline else { return SaveDecision(choice: answer, against: against) }
        let open = missing.map(\.id)
        let here = heads.filter { !open.contains($0.id) }
        let settles = here.allSatisfy { $0.digest == digest } ? [] : here.map(\.id)
        return SaveDecision(choice: answer, against: against, settles: settles, leavesOpen: open)
    }
}

/// Which copy a session starts from, the cloud version that was compared, the heads a player's
/// choice settles, and those it leaves open because their save isn't here. Only a decision that
/// settles heads records a choice in the lineage.
public struct SaveDecision: Hashable, Sendable {
    public var choice: SaveChoice
    public var against: Digest?
    public var settles: [String]
    public var leavesOpen: [String]

    public init(choice: SaveChoice, against: Digest? = nil, settles: [String] = [], leavesOpen: [String] = []) {
        self.choice = choice
        self.against = against
        self.settles = settles
        self.leavesOpen = leavesOpen
    }
}

/// The pre-launch comparison of a save on this device with its cloud copy.
public enum SaveCheck: Hashable, Sendable {
    /// No question: launch with this decision, which settles nothing.
    case ready(SaveDecision)
    case ask(SaveQuestion)
}

/// Answers the app layer gives while a launch runs.
public protocol LaunchDecisions: Sendable {
    /// The player's choice for their own save or the device's, or nil to stop the launch (and
    /// wait for the cloud).
    func answer(_ question: SaveQuestion, about save: SaveKind) async -> SaveChoice?
    /// Whether to go on despite a warning, such as the game playing on another device.
    func proceed(despite warning: Reason) async -> Bool
}

/// The session running on this device.
public struct ActiveSession: Hashable, Sendable {
    public var id: SessionID
    public var title: TitleID
    public var started: Date
    public var playable: Date?
    public var room: RoomRef?
    /// What the running build can do on this device, so the in-game overlay offers only that.
    public var capabilities: Set<Capability>

    public init(id: SessionID, title: TitleID, started: Date, playable: Date? = nil, room: RoomRef? = nil, capabilities: Set<Capability> = []) {
        self.id = id
        self.title = title
        self.started = started
        self.playable = playable
        self.room = room
        self.capabilities = capabilities
    }
}

public enum SessionChange: Hashable, Sendable {
    case started(SessionID)
    case playable(SessionID)
    /// The player asked for the in-game overlay from inside the game.
    case overlayRequested(SessionID)
    /// The game is running without the code of these mods.
    case modsNotStarted(SessionID, TitleID, [WorkshopEntryID])
    case ended(PlayRecord)
}

/// Starting and ending sessions, play time, and the only publisher of "playing". Settles each
/// session exactly once, also after the system killed it.
public protocol PlaySessions: Sendable {
    /// What the Play button does for a game right now (`PlayAction.decide` on this device's facts).
    func play(_ title: TitleID) async -> PlayAction
    /// Checks the install and saves, resolves settings and overlays, takes the seat this device
    /// has in the room when there is one, and starts the engine. Returns once the session
    /// started. A launch that fails or is cancelled leaves the player in the room.
    func start(_ request: LaunchRequest, decisions: any LaunchDecisions) async throws(Reason) -> SessionID
    /// The seat the player asks for in a room, hosted or joined, to play `title` there: under
    /// their own identity among friends, and in a public room under a new one each time, so
    /// strangers' games can't link the person to anything else. `notInstalled` without a build
    /// of the game.
    func seat(for title: TitleID, in kind: RoomState.Kind) async throws(Reason) -> SeatRequest
    /// What a room must match for the game as it is installed here, with the mods chosen for it.
    /// `notInstalled` without a build of the game.
    func compatibility(of title: TitleID) async throws(Reason) -> RoomCompatibility
    func stop() async
    func current() async -> ActiveSession?
    /// The settings the running session can change now; empty when nothing runs.
    func liveSettings() async -> Set<SettingID>
    /// Applies a setting to the running game. Keeping the value is the settings module's job;
    /// this only changes it now. `sessionEnded` when nothing runs, `unsupported` when the
    /// session can't change that setting live.
    func applyLive(_ value: SettingValue, to setting: SettingID) async throws(Reason)
    /// Shows or hides the in-game overlay over the running game. While it shows, it takes the
    /// input, and a game played alone is suspended as a console's home menu suspends it; a game
    /// in a room keeps running, so the others aren't held up.
    func showOverlay(_ shown: Bool) async
    /// Puts the running game in front of the app again. `sessionEnded` when nothing runs,
    /// `unsupported` when the engine can't.
    func bringForward() async throws(Reason)
    /// Saves a picture of the game's next frame, without the overlay or touch controls, to the
    /// device's photos. `unsupported` when the running build can't.
    func takeScreenshot() async throws(Reason)
    /// Holds the amiibo in a dump file to the running game's reader. `malformed` when the file
    /// is no amiibo dump, `busy` while the game is still reading the last one, `unsupported`
    /// when the build can't.
    func scanAmiibo(_ file: URL) async throws(Reason)
    /// The value search of the game running now; nil when nothing runs or its engine has none.
    func valueSearch() async -> (any ValueSearch)?
    /// Tells a running session of `title` that its cheats changed on disk, so a cheat added or
    /// edited counts at once; nothing happens when the game isn't running or can't take it.
    func cheatsChanged(of title: TitleID) async
    /// Settled sessions from every device of the person, newest first.
    func records(of title: TitleID?) async throws(Reason) -> [PlayRecord]
    /// Play time across devices, with overlapping time counted once.
    func playTime(of title: TitleID) async throws(Reason) -> Duration
    /// Settles sessions the engine left unsettled; called at app start.
    func settleUnfinished() async
    /// Takes in play records carried over from an older app (a one-time conversion), stored and
    /// synced like settled sessions. Records whose session is already known are skipped; returns
    /// how many were new.
    func importRecords(_ records: [PlayRecord]) async throws(Reason) -> Int
    func changes() -> AsyncStream<SessionChange>
}

/// A kept copy of a save at one commit.
public struct SaveSnapshot: Hashable, Sendable {
    public var title: TitleID
    public var part: SavePart
    public var commit: Int
    public var gameBuild: GameBuildID
    public var digest: Digest
    public var taken: Date
    /// The folder the engine filled, in its own layout; read-only. Only the engine runtime restores it.
    public var location: URL

    public init(title: TitleID, part: SavePart, commit: Int, gameBuild: GameBuildID, digest: Digest, taken: Date, location: URL) {
        self.title = title
        self.part = part
        self.commit = commit
        self.gameBuild = gameBuild
        self.digest = digest
        self.taken = taken
        self.location = location
    }
}

public enum SaveChange: Hashable, Sendable {
    /// A save was committed and snapshotted.
    case committed(TitleID, SaveCommit)
    /// The save, its backups or its cloud copy changed. The engine sends a commit to the cloud
    /// a few seconds after `committed`, so this is what says it has arrived there.
    case changed(TitleID)
}

/// Where a save stands, for a page that shows it: the comparison a launch makes, with
/// the two copies it compared and where the cloud copy lives.
public struct SaveStanding: Hashable, Sendable {
    /// The cloud the save syncs with; nil for a player who keeps saves on this device only.
    public var cloud: SaveCloudStatus?
    /// The folder the cloud copy is kept in, once the cloud answered.
    public var folder: URL?
    public var local: SaveVersion?
    public var cloudCopy: SaveVersion?
    /// What a launch does now: goes ahead on this decision, or asks the player.
    public var check: SaveCheck

    public init(cloud: SaveCloudStatus?, folder: URL?, local: SaveVersion?, cloudCopy: SaveVersion?, check: SaveCheck) {
        self.cloud = cloud
        self.folder = folder
        self.local = local
        self.cloudCopy = cloudCopy
        self.check = check
    }
}

/// Saves: the pre-launch comparison, the plan the engine follows, snapshots and rollback.
/// Cloud copies are written only by the engine's own sync; this module decides whether it
/// runs and which version a session starts from. A player's own save and the one the device's
/// players share each have their own history, backups and question.
public protocol Saves: Sendable {
    /// The saves a game keeps for the player in `slot`: their own first, then the device's.
    func parts(of title: TitleID, for slot: UserSlot) async -> [SavePart]
    /// Compares a save here with its cloud copy: the engine names both copies, the save lineage says
    /// whether they lie on one line of play. A launch goes ahead without asking only when the
    /// lineage has one head and both copies are on its path. `expected` is the last commit any
    /// of the person's devices recorded, so a slower cloud is noticed too.
    func check(_ title: TitleID, part: SavePart, expected: Digest?) async throws(Reason) -> SaveCheck
    /// What `check` decides, with the copies it compared and the cloud folder, so a page can show
    /// the state a launch would meet. Writes nothing the check itself doesn't.
    func standing(of title: TitleID, part: SavePart, expected: Digest?) async throws(Reason) -> SaveStanding
    /// Turns the decisions for a session of the player in `slot` into what the engine does.
    /// Throws `cloudChanged` when a cloud copy is no longer the one its decision was made against,
    /// before taking anything or recording a choice; the caller checks again. Keeps each copy
    /// being replaced, local or cloud, as a snapshot, throws `saveHeldByMod` before replacing a
    /// save here that a mod still holds, and records a choice in the lineage when a
    /// decision settles heads. The player going offline keeps every save here. The other online
    /// players' saves are brought up to date when that needs no answer, and stay as they are, out
    /// of this session's sync, when it does.
    func plan(_ title: TitleID, playing slot: UserSlot, decisions: [SavePart: SaveDecision]) async throws(Reason) -> SavePlan
    /// Keeps the save here as a snapshot before a start that loads a mod's code, once for each
    /// mod, part and installed build. Without a save nothing is kept, and a later start asks again.
    func keepBeforeMod(_ mod: WorkshopEntryID, of title: TitleID, part: SavePart, build: InstalledBuild) async throws(Reason)
    /// Records a commit of `session` the engine reported in the lineage and snapshots it, once:
    /// the same commit again (a replay of the session's evidence) adds nothing and finishes only
    /// what failed before. Throws when either write failed, so the caller keeps the evidence and
    /// calls again; commits of a session go in order.
    func committed(_ title: TitleID, _ commit: SaveCommit, session: SessionID, gameBuild: GameBuildID) async throws(Reason)
    /// The save's history from every device, this device's entries the cloud doesn't hold yet
    /// included.
    func lineage(of title: TitleID, part: SavePart) async throws(Reason) -> SaveLineage
    /// Snapshots of a save by commit, oldest first.
    func snapshots(of title: TitleID, part: SavePart) async throws(Reason) -> [SaveSnapshot]
    /// Puts a snapshot back while no session runs. The save it replaces is kept as a snapshot
    /// first, and nothing is replaced if that fails.
    func restore(_ snapshot: SaveSnapshot) async throws(Reason)
    /// Removes a snapshot and its kept folder for good. The save, its history and the other
    /// snapshots stay; a snapshot already gone throws `notFound`.
    func deleteSnapshot(_ snapshot: SaveSnapshot) async throws(Reason)
    /// Keeps a save from outside this app's history (an older copy carried over from another
    /// launcher) as a snapshot the player can restore. `folder` has the layout
    /// `EngineRuntime.snapshotSave` writes and is copied whole, never read; `digest` is the one
    /// the engine's save report gives those bytes, and `taken` when they were last written.
    /// Keeping bytes the save already has a snapshot of adds nothing.
    func keepOutsideSave(_ folder: URL, of title: TitleID, part: SavePart, digest: Digest, taken: Date) async throws(Reason)
    /// The games the player has a save history of on this device, the device's saves included.
    func titles() async throws(Reason) -> [TitleID]
    /// Copies what the player has saved in a game here, their own save and the device's, to
    /// `folder`, laid out so that `findSaves` reads it back. Changes nothing here or in the cloud.
    /// False, with nothing written, when this device holds no save of the game; `busy` while the
    /// game runs.
    func export(_ title: TitleID, playedBy name: String, to folder: URL) async throws(Reason) -> Bool
    /// The same for one kept copy.
    func export(_ snapshot: SaveSnapshot, playedBy name: String, to folder: URL) async throws(Reason)
    /// The game saves in `source`, a folder of files brought from elsewhere, as the engine of
    /// `title` (or this device's engine) finds them; `title` is the game when the files don't
    /// name it. Each is staged in a folder of its own that `importSave` takes, until the next
    /// `findSaves` clears them.
    func findSaves(in source: URL, of title: TitleID?) async throws(Reason) -> [FoundSave]
    /// Makes a save from outside this app's history the save of the player in `slot`, or the
    /// device's when it is one, while no session runs. It is kept as a snapshot, the save it
    /// replaces is kept first, and the lineage records it as converted on top of the current save,
    /// so the next launch takes it without asking, and it goes to the cloud at once. A save the
    /// history already holds is never put again: that returns nil and changes nothing. Otherwise
    /// returns the save as it is now.
    func importSave(_ save: FoundSave, of title: TitleID, slot: UserSlot) async throws(Reason) -> SaveVersion?
    /// Sends the saves no session ends to send, for every game this device keeps a history of: one
    /// `restore` or `importSave` put in place while the cloud couldn't be reached, or a
    /// session's the engine couldn't send. A save goes only when it is the tip of its one line of
    /// play and the cloud doesn't hold it, so a fork waits for the player and another device's
    /// newer save is never replaced. Called at app start; `restore` and `importSave` do the
    /// same for their own game as they finish.
    func sendWaiting() async
    /// The same for one game, as each of its sessions ends.
    func sendWaiting(of title: TitleID) async
    /// Removes a player's own saves from this device with their history and backups. The device's
    /// saves and every cloud copy stay. `busy` while a session runs.
    func eraseSaves(of slot: UserSlot) async throws(Reason)
    /// The title's policy, synced across the person's devices; `SavePolicy.standard` when none was chosen.
    func policy(of title: TitleID) async -> SavePolicy
    /// Throws `malformed` for a console user that isn't 16 hex digits.
    func setPolicy(_ policy: SavePolicy) async throws(Reason)
    func changes() -> AsyncStream<SaveChange>
}
