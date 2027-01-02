/// Why something can't be done or failed: the one error type every Potoo protocol throws.
///
/// A reason is data, not text: a stable `code` the interface turns into words, and `details`
/// it may show (a step name, a size). Every entry point that asks the same question gets the
/// same reason from the same place, so the library, an invite card and a notification agree.
/// Codes travel on the wire (build results, play records), so every code is declared below,
/// once; details carry what varies.
public struct Reason: Error, Hashable, Codable, Sendable, CustomStringConvertible {
    public var code: String
    public var details: [String: String]

    private init(code: String, details: [String: String]) {
        self.code = code
        self.details = details
    }

    /// The same reason with more details, such as the failed step.
    public func with(_ details: [String: String]) -> Reason {
        Reason(code: code, details: self.details.merging(details) { $1 })
    }

    /// Wraps any error: a `Reason` stays itself, cancellation becomes `.cancelled`.
    public init(_ error: any Error) {
        switch error {
        case let reason as Reason: self = reason
        case is CancellationError: self = .cancelled
        default: self = Reason.unexpected.with(["error": String(describing: error)])
        }
    }

    /// Whether the condition behind this reason passes by itself (the network, free space, the
    /// online identity opening, a host appearing), so work it stopped resumes without the player;
    /// every other reason holds until the player acts.
    public var passes: Bool {
        Self.passing.contains(code)
    }

    private static let passing: Set<String> = Set([offline, notEnoughSpace, noOnlineIdentity, unknownHost, gamesLocationDisconnected, saveFolderDisconnected].map(\.code))

    /// Whether the signing page is where the player puts this right.
    public var asksForCertificate: Bool {
        [Reason.signingCertificateNeeded, .signingCertificateExpired, .signingCertificateForAnotherApp].contains { $0.code == code }
    }

    /// The code with only the details that are numbers (sizes, counts), for log lines, which
    /// carry no names or text.
    public var logged: String {
        let numbers = details.filter { Int64($0.value) != nil }.sorted { $0.key < $1.key }
        return ([code] + numbers.map { "\($0.key)=\($0.value)" }).joined(separator: " ")
    }

    public var description: String {
        details.isEmpty ? code : "\(code) \(details.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))"
    }

    /// Not enough space on the drive named `volume` (empty for the start-up disk).
    public static func notEnoughSpace(needed: Int64, available: Int64, volume: String) -> Reason {
        let sizes = ["needed": String(needed), "available": String(available)]
        return notEnoughSpace.with(volume.isEmpty ? sizes : sizes.merging(["volume": volume]) { $1 })
    }

    private static func declare(_ code: String) -> Reason {
        Reason(code: code, details: [:])
    }
}

extension Reason {
    public static let cancelled = declare("cancelled")
    public static let unexpected = declare("unexpected")
    public static let notFound = declare("not-found")
    public static let busy = declare("busy")
    public static let unsupported = declare("unsupported")
    public static let malformed = declare("malformed")
    public static let tooLarge = declare("too-large")
    public static let encodingFailed = declare("encoding-failed")
    public static let alreadyRegistered = declare("already-registered")
    /// Data from a newer app version: an unknown kind or a format version above ours.
    public static let needsNewerApp = declare("needs-newer-app")
    public static let offline = declare("offline")
    /// `needed` and `available` in bytes; `volume` names the drive when it isn't the start-up disk.
    public static let notEnoughSpace = declare("not-enough-space")
    public static let damagedFile = declare("damaged-file")
    /// Something saved on this machine can't be read; it was kept and nothing was changed. `file`
    /// names it when it is a file of its own.
    public static let unreadableData = declare("unreadable-data")
    public static let missingCapability = declare("missing-capability")

    public static let unknownEngine = declare("unknown-engine")
    public static let unknownHost = declare("unknown-host")
    /// A game made of picked files can only be prepared again from them.
    public static let gameFileNeeded = declare("game-file-needed")
    /// No engine here plays the picked file.
    public static let gameFileUnknown = declare("game-file-unknown")
    /// The files picked together belong to more than one game.
    public static let gameFilesApart = declare("game-files-apart")
    /// An update or add-on was picked without its game.
    public static let gameFileNeedsGame = declare("game-file-needs-game")
    public static let noPlayChoice = declare("no-play-choice")
    public static let notInstalled = declare("not-installed")
    public static let noFallback = declare("no-fallback")
    /// The installed build's engine can't do what this app asks of every session; a newer build of the game can.
    public static let engineTooOld = declare("engine-too-old")
    /// The installed build's engine can't keep a room's other players away from the rest of this
    /// device; a newer build of the game can. It still plays outside rooms.
    public static let engineTooOldForRooms = declare("engine-too-old-for-rooms")
    /// The build sets the audio session itself, which closes a call's microphone.
    public static let engineTooOldForCalls = declare("engine-too-old-for-calls")
    /// The build can't hand out its picture and sound; a newer build of the game can.
    public static let engineTooOldToShare = declare("engine-too-old-to-share")
    /// The build takes no controllers from other devices; a newer build of the game does.
    public static let engineTooOldForGuests = declare("engine-too-old-for-guests")
    /// The player hasn't let Potoo use the microphone.
    public static let microphoneNotAllowed = declare("microphone-not-allowed")
    /// The microphone opened but gave no sound.
    public static let microphoneSilent = declare("microphone-silent")
    /// Nobody took the connection test on another device.
    public static let connectionTestNotAccepted = declare("connection-test-not-accepted")
    /// The player hasn't let Potoo record a game's window, which macOS asks for.
    public static let screenRecordingNotAllowed = declare("screen-recording-not-allowed")
    /// Nobody in a call could be reached any more.
    public static let callDropped = declare("call-dropped")
    /// As many people as a call holds are in it already.
    public static let callFull = declare("call-full")
    public static let firstLaunchFailed = declare("first-launch-failed")
    /// This device has no certificate to sign games with, and iOS runs only signed code.
    public static let signingCertificateNeeded = declare("signing-certificate-needed")
    public static let signingCertificateExpired = declare("signing-certificate-expired")
    /// The app was installed with another certificate (`team` when even the team differs), so the
    /// system wouldn't load what this one signs.
    public static let signingCertificateForAnotherApp = declare("signing-certificate-for-another-app")
    /// The file isn't a certificate with its private key.
    public static let signingCertificateUnreadable = declare("signing-certificate-unreadable")
    public static let signingPasswordWrong = declare("signing-password-wrong")
    /// The game's code couldn't be signed on this device, or the system doesn't accept its signature.
    public static let signingFailed = declare("signing-failed")
    public static let buildFailed = declare("build-failed")
    /// This machine has no engine set up to build with, so it can't be a build host yet.
    public static let engineNotSetUp = declare("engine-not-set-up")
    /// The host's owner turned the engine off; `engine` names it.
    public static let engineOff = declare("engine-off")
    /// A build host found a game file and hasn't read it yet.
    public static let gameFileNotRead = declare("game-file-not-read")
    /// The system doesn't let the host open a game folder; `error` is what it said.
    public static let gameFolderUnreadable = declare("game-folder-unreadable")

    /// The build host can't get the engine version it is set to build with, `commit`.
    public static let engineVersionMissing = declare("engine-version-missing")
    /// The build host doesn't offer version `commit` of `engine`.
    public static let engineVersionNotOffered = declare("engine-version-not-offered")
    /// None of the build host's engines can build this game for this device.
    public static let noEngineForDevice = declare("no-engine-for-device")
    /// The engine's games run on `version` of this device's system or later.
    public static let engineNeedsNewerSystem = declare("engine-needs-newer-system")
    /// The device's chip can't do something the engine needs.
    public static let engineNeedsNewerChip = declare("engine-needs-newer-chip")
    /// The engine doesn't build on the build host's operating system.
    public static let engineNotForHost = declare("engine-not-for-host")
    /// No Xcode on the build host's Mac fits the engine, which needs `version` or later.
    public static let noCompiler = declare("no-compiler")
    /// Someone plays a game on the build host's machine; its work goes on when they stop.
    public static let hostPlaying = declare("host-playing")

    public static let sessionEnded = declare("session-ended")
    public static let launchFailed = declare("launch-failed")
    public static let playingElsewhere = declare("playing-elsewhere")
    public static let noOnlineIdentity = declare("no-online-identity")
    /// The games are on a drive that isn't connected; `volume` names it.
    public static let gamesLocationDisconnected = declare("games-location-disconnected")
    /// The games can't move into their own folder, or into a folder they hold.
    public static let gamesLocationInside = declare("games-location-inside")
    /// The chosen folder already has a games folder with something in it; `folder` is its path.
    public static let gamesFolderTaken = declare("games-folder-taken")
    public static let hostNotStarted = declare("host-not-started")
    public static let buildsFolderInUse = declare("builds-folder-in-use")
    /// The drive can't hold the games because its format has no hard links; `volume` names it.
    public static let gamesLocationNoHardLinks = declare("games-location-no-hard-links")
    public static let tooManyPlayers = declare("too-many-players")
    public static let lastPlayer = declare("last-player")
    public static let invalidName = declare("invalid-name")
    public static let identityInUse = declare("identity-in-use")
    public static let gameRunning = declare("game-running")
    /// The game before this one hasn't finished ending in Potoo's process, so no other can start there.
    public static let previousGameEnding = declare("previous-game-ending")
    /// The device has no passcode or password to confirm its owner with.
    public static let devicePasscodeNeeded = declare("device-passcode-needed")
    public static let keeperHasDevices = declare("keeper-has-devices")
    /// This device signed out, but the main device wasn't reached, so it still lists this device.
    public static let stillListed = declare("still-listed")
    public static let cloudUnavailable = declare("cloud-unavailable")
    /// The cloud copy changed after the saves were compared; compare again.
    public static let cloudChanged = declare("cloud-changed")
    /// The folder the player keeps saves in is on a drive that isn't connected; `volume` names it.
    public static let saveFolderDisconnected = declare("save-folder-disconnected")
    /// The folder the player keeps saves in was deleted, or Potoo may no longer open it; choosing it again helps.
    public static let saveFolderMissing = declare("save-folder-missing")
    /// The folder picked for saves holds something else of Potoo's, or is inside it.
    public static let saveFolderInUse = declare("save-folder-in-use")
    /// Saves can't be replaced safely in the folder picked for them, because of its drive's format, the app it belongs to, or a link in place of Potoo's folder in it.
    public static let saveFolderUnfit = declare("save-folder-unfit")
    /// The player's saves sync through iCloud, and this copy of the app has no iCloud storage.
    public static let saveICloudMissing = declare("save-icloud-missing")

    public static let roomClosed = declare("room-closed")
    public static let roomFull = declare("room-full")
    /// A void ticket, a removed or blocked member, or a denied request.
    public static let roomNotAllowed = declare("room-not-allowed")
    public static let inviteExpired = declare("invite-expired")
    public static let buildMismatch = declare("build-mismatch")
    public static let notHost = declare("not-host")
    /// This device already hosts an open room, the one in `details["room"]`; a device hosts
    /// one room at a time.
    public static let hostingRoom = declare("hosting-room")
    public static let publicConsentRequired = declare("public-consent-required")
    public static let roomServerNotRunning = declare("room-server-not-running")
    public static let roomUnreachable = declare("room-unreachable")

    public static let settingLayerNotAllowed = declare("setting-layer-not-allowed")
    public static let settingGlobalOnly = declare("setting-global-only")
    public static let settingValueInvalid = declare("setting-value-invalid")

    public static let notConsoleKeys = declare("not-console-keys")
    public static let consoleKeysNeeded = declare("console-keys-needed")
    public static let consoleKeysTooOld = declare("console-keys-too-old")
    public static let notSystemSoftware = declare("not-system-software")
    public static let notAmiibo = declare("not-amiibo")
    /// The folder of the player's amiibo can't be opened now.
    public static let amiiboUnreadable = declare("amiibo-unreadable")
    /// The folder of a game's cheats can't be opened now.
    public static let cheatsUnreadable = declare("cheats-unreadable")
    public static let cheatNameInvalid = declare("cheat-name-invalid")
    public static let cheatNameTaken = declare("cheat-name-taken")
    /// `line` is the first line that isn't code, counted from 1; 0 when there is no code at all.
    public static let cheatCodeInvalid = declare("cheat-code-invalid")
    /// Text that is no number of the kind searched for.
    public static let valueInvalid = declare("value-invalid")
    /// A search matched more places than the engine keeps; it has to be narrowed by a value first.
    public static let tooManyPlaces = declare("too-many-places")
    /// The game no longer has the memory a found place was in.
    public static let placeGone = declare("place-gone")

    public static let unknownWorkshopKind = declare("unknown-workshop-kind")
    public static let unknownMod = declare("unknown-mod")
    public static let modDoesNotFit = declare("mod-does-not-fit")
    public static let modNotDownloaded = declare("mod-not-downloaded")
    /// Two mods bring the same game file; details name both and the file.
    public static let modConflict = declare("mod-conflict")
    /// The picked folder or archive holds nothing the engine reads as a mod.
    public static let noModFound = declare("no-mod-found")
    public static let noPSPModFound = declare("no-psp-mod-found")
    /// The mod's own folders name another game.
    public static let modForAnotherGame = declare("mod-for-another-game")
    /// The mod brings a kind of content this device can't use yet; details name the kind.
    public static let modPartUnsupported = declare("mod-part-unsupported")
    public static let modNotInRooms = declare("mod-not-in-rooms")
    public static let saveHeldByMod = declare("save-held-by-mod")
    /// A mod a friend shared has the name of another mod already on this device.
    public static let modNameTaken = declare("mod-name-taken")
    /// A picked file that is no archive the app can open.
    /// The file is no `.zip`, and no other archive can be opened.
    public static let archiveUnreadable = declare("archive-unreadable")
    /// A `.zip` that is broken or not all there; `error` is what the unpacking said.
    public static let archiveDamaged = declare("archive-damaged")
}

/// Whether an action is offered, and if not, why.
public enum Availability: Hashable, Sendable {
    case available
    case unavailable(Reason)

    public var isAvailable: Bool {
        if case .available = self { true } else { false }
    }
}
