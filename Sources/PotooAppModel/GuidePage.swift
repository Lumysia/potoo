import PotooInterface

/// The pages of the setup guide, in the order they come. The raw values are stored.
public enum GuidePage: String, CaseIterable, Hashable, Sendable {
    case welcome
    case start
    case bringIdentity
    case you
    case identity
    case recoveryPhrase
    case buildHost
    case storage
    case consoleFiles
    case macNeeds
    case gameFolders
    case gameSigning
    case saves
    case firstGame
    case sharing
    /// Stored under the name it began with.
    case permissions = "notifications"
    case accent
    case controller
    case ready

    public static func order(on device: DeviceClass) -> [GuidePage] {
        allCases.filter { page in
            switch page {
            case .bringIdentity: false
            case .storage, .macNeeds, .consoleFiles, .gameFolders: device == .mac
            case .accent, .controller: device != .mac
            default: true
            }
        }
    }

    /// What the guide goes on to when nothing past this page applies.
    static let last = GuidePage.ready
}

/// What the guide knows about this device when it decides which page comes next.
struct GuideFacts: Hashable, Sendable {
    var isOnline = false
    var isBringingIdentity = false
    var holdsUnsavedPhrase = false
    var hasBuildHost = false
    var hasAskedHost = false
    /// Whether a build host lists games, or could: another one, or this Mac with an engine and a
    /// folder of games.
    var canChooseGame = false
    var isBuildHost = false
    var enginesAreReady = false
    /// Whether an engine lacks something only a person can put on this Mac.
    var enginesNeedHelp = false
    var hasConsoleFiles = false
    var hasGameFolders = false
    var signingIsRequired = false
    var canSign = false
    var canSyncSaves = false
    /// Whether nothing is chosen for where saves are synced, or only a person can put it right.
    var saveSyncNeedsPerson = false
    var hasGames = false
    var noticesAreDecided = false
    var hasAccent = false
    /// A code or certificate a link brought, which its page still has to deal with.
    var pending: Set<GuidePage> = []

    /// Whether the page means anything on this device as it is now.
    func applies(_ page: GuidePage) -> Bool {
        switch page {
        case .start, .identity: !isOnline
        case .bringIdentity: !isOnline && isBringingIdentity
        case .recoveryPhrase: holdsUnsavedPhrase
        case .buildHost, .sharing: isOnline
        case .saves: isOnline && canSyncSaves
        case .macNeeds, .consoleFiles, .gameFolders: isBuildHost
        case .gameSigning: signingIsRequired
        case .firstGame: isOnline && hasBuildHost && canChooseGame
        case .welcome, .you, .storage, .permissions, .accent, .controller, .ready: true
        }
    }

    /// Whether the page's question is answered already, so that a first run passes it.
    func isSettled(_ page: GuidePage) -> Bool {
        guard !pending.contains(page) else { return false }
        return switch page {
        case .you: isOnline
        case .buildHost: hasBuildHost
        case .macNeeds: enginesAreReady
        case .consoleFiles: hasConsoleFiles
        case .gameFolders: hasGameFolders
        case .gameSigning: canSign
        case .firstGame: hasGames
        case .accent: hasAccent
        case .welcome, .start, .bringIdentity, .identity, .recoveryPhrase, .storage, .saves, .sharing, .permissions, .controller, .ready: false
        }
    }

    /// Whether going on from the page leaves something undone.
    func leavesUndone(_ page: GuidePage) -> Bool {
        switch page {
        case .identity: !isOnline
        case .buildHost: !hasBuildHost && !hasAskedHost
        case .macNeeds: enginesNeedHelp
        case .saves: saveSyncNeedsPerson
        case .consoleFiles, .gameFolders, .gameSigning, .firstGame: !isSettled(page)
        case .permissions: !noticesAreDecided
        case .welcome, .start, .bringIdentity, .you, .recoveryPhrase, .storage, .sharing, .accent, .controller, .ready: false
        }
    }
}
