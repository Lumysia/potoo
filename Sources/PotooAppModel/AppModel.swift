import Foundation
import Observation
import PotooInterface
import class BurrowCore.Burrow
import enum BurrowCore.Scope
import typealias BurrowCore.PersonID

/// A page of Friends: a chat, or the people asking to be friends, or those blocked.
nonisolated public enum FriendsDestination: Hashable, Sendable {
    case chat(Scope)
    case requests
    case blocked
}

@Observable
public final class AppModel {
    public var section = AppSection.home
    /// Each section's own stack of game pages, so a game opened from Home stays in Home.
    public var paths: [AppSection: [LibraryDestination]] = [:]
    /// The game Home leads with, which its banners follow and the Game menu acts on.
    public var featured: TitleID?
    /// What the player opened over the window. The Play panel and an identity's setup go over
    /// it, and it is back once they close.
    private var opened: AppPresentation?
    /// What Friends shows beside or over its list, if anything.
    public var friendsDestination: FriendsDestination?
    public let library: LibraryModel
    public let downloads: DownloadsModel
    public let play: PlayModel
    public let identity: IdentityModel
    public let services: AppServices
    public let hostPeople: BuildHostPeople
    public let saveImport: SaveImportModel
    public let appearance: AppearanceModel
    /// Opens this player's part of the app again and then goes to the route; set by whoever
    /// opened it, so an identity set up here takes effect everywhere.
    public var reopen: ((AppRoute?) -> Void)?
    @ObservationIgnored private var attachmentStores: [ObjectIdentifier: AttachmentStore] = [:]
    @ObservationIgnored private var playingFriends: [ObjectIdentifier: FriendsPlaying] = [:]
    private let followingDownloads: Task<Void, Never>

    public init(services: AppServices) {
        self.services = services
        hostPeople = BuildHostPeople(builds: services.buildClient)
        library = LibraryModel(services: services)
        let downloads = DownloadsModel(services: services)
        self.downloads = downloads
        followingDownloads = Task { await downloads.follow() }
        play = PlayModel(services: services)
        saveImport = SaveImportModel(services: services)
        appearance = AppearanceModel(settings: services.settings)
        identity = IdentityModel(opened: services.burrow, players: services.players, player: services.player)
        identity.onFinish { [weak self] route in
            guard let self else { return }
            if let reopen { reopen(route) } else if let route { open(route) }
        }
    }

    /// What the window shows over its sections now. Me shows an identity's setup itself.
    public var presented: AppPresentation? {
        if let panel = play.panel { return .play(panel) }
        if identity.step != nil, opened != .me { return .identity }
        return opened
    }

    /// Shows this over the window, in place of what the player had open.
    public func present(_ presentation: AppPresentation) {
        opened = presentation
    }

    /// Closes this if it is what the window shows; what has taken its place stays.
    public func dismiss(_ presentation: AppPresentation) {
        guard presentation == presented else { return }
        switch presentation {
        case .play: play.closePanel()
        case .identity: identity.cancel()
        default: opened = nil
        }
    }

    /// The question the window asks, if that is what it shows.
    public var confirming: GameConfirmation? {
        get {
            if case .confirmation(let question) = presented { question } else { nil }
        }
        set {
            if let newValue {
                present(.confirmation(newValue))
            } else if case .confirmation = opened {
                opened = nil
            }
        }
    }

    /// Opens a file or link that came from outside the app. Anyone can write a link and put it
    /// on a web page, so one that would start a game or take the player into a room asks first.
    public func open(_ url: URL) {
        if url.isFileURL {
            Task { await saveImport.bring([url]) }
            return
        }
        guard let route = try? AppRoute(url: url) else { return }
        if route.actsAtOnce {
            confirming = .linked(route)
        } else {
            open(route)
        }
    }

    /// What waits for the player in Friends: unread messages and friend requests.
    public var friendsBadge: Int {
        guard let burrow = identity.burrow else { return 0 }
        let unread = burrow.conversations.list.items.filter { !$0.isMuted }.map(\.unread).reduce(0, +)
        return unread + burrow.friends.directory.requests.count
    }

    public func open(_ route: AppRoute) {
        guard identity.isOnline || !route.needsOnlineIdentity else {
            identity.begin(resuming: route)
            return
        }
        switch route {
        case .section(let section):
            self.section = section
        case .me:
            present(.me)
        case .game(let title):
            section = .library
            paths[.library] = [.game(title)]
        case .downloads:
            section = .library
            paths[.library] = []
            present(.downloads(.library))
        case .addGame:
            section = .library
            present(.addGame)
        case .addFriend:
            section = .friends
            present(.addFriend)
        case .newMoment:
            section = .activity
            present(.newMoment)
        case .play(let title):
            Task { await play.play(title) }
        case .join(let pass):
            Task { play.failure = await play.join(pass) }
        case .friend(let person):
            present(.profile(person))
        case .chat(let person):
            guard let id = BurrowCore.PersonID(person.rawValue) else { return }
            if case .profile = opened { opened = nil }
            section = .friends
            friendsDestination = .chat(.pair(id))
        }
    }

    /// Opens the Play panel on Play Together for a game, its next room inviting the chat if there
    /// is one. The person's page it was asked from doesn't come back after it.
    public func playTogether(_ title: TitleID, inviting chat: InviteChat? = nil) async {
        let page = opened
        await play.playTogether(title, inviting: chat)
        if opened == page, play.failure == nil { opened = nil }
    }

    public func confirmInstall(_ title: TitleID) {
        confirming = library.games.first { $0.id == title }.map(GameConfirmation.install)
    }

    public func confirmStop(_ title: TitleID) {
        confirming = library.games.first { $0.id == title }.map(GameConfirmation.stop)
    }

    public func confirmQuit(_ title: TitleID) {
        confirming = library.games.first { $0.id == title }.map(GameConfirmation.quit)
    }

    public func confirmRemoval(_ title: TitleID) {
        confirming = library.games.first { $0.id == title }.map(GameConfirmation.remove)
    }

    /// The game the section in front is about: the one whose page is open, else the one Home
    /// leads with or the Library has selected; what the Game menu acts on.
    public var currentGame: Game? {
        let title: TitleID? = switch section {
        case .home: paths[section]?.last?.title ?? featured
        case .library: paths[section]?.last?.title ?? library.selectedGame?.id
        case .friends, .activity: paths[section]?.last?.title
        }
        return title.flatMap { title in library.games.first { $0.id == title } }
    }

    /// Opens a page on top of the section shown now.
    public func push(_ destination: LibraryDestination) {
        paths[section, default: []].append(destination)
    }

    /// Takes a game off this device and closes every page and sheet that was about it; returns
    /// why it couldn't.
    public func remove(_ title: TitleID) async -> Reason? {
        let failure = await library.remove(title)
        if failure == nil {
            for section in paths.keys { paths[section]?.removeAll { $0.title == title } }
            if case .gameSettings(let request) = opened, request.title == title { opened = nil }
        }
        return failure
    }

    deinit {
        followingDownloads.cancel()
    }

    public func run() async {
        async let library: Void = library.follow()
        async let overlay: Void = play.followOverlay()
        async let now: Void = play.followNow()
        async let imports: Void = saveImport.pickUp()
        async let appearance: Void = appearance.follow()
        _ = await (library, overlay, now, imports, appearance)
    }

    public func detail(of title: TitleID) -> GameDetailModel {
        GameDetailModel(title: title, services: services)
    }

    public func installOptions(of title: TitleID) -> InstallOptionsModel {
        InstallOptionsModel(title: title, services: services)
    }

    public func home() -> HomeModel {
        HomeModel(library: library, play: play)
    }

    public func friends(on burrow: Burrow) -> FriendsModel {
        FriendsModel(burrow: burrow, services: services, attachments: attachments(on: burrow), playing: playing(on: burrow), hosts: hostPeople)
    }

    public func profile(of person: PotooInterface.PersonID, on burrow: Burrow) -> FriendProfileModel {
        FriendProfileModel(id: person, burrow: burrow, services: services, playing: playing(on: burrow))
    }

    public func moments(on burrow: Burrow) -> MomentsModel {
        MomentsModel(burrow: burrow, media: attachments(on: burrow), services: services, hosts: hostPeople)
    }

    public func friendsActivity(on burrow: Burrow) -> FriendsActivity {
        FriendsActivity(friends: friends(on: burrow), library: library)
    }

    public func attachments(on burrow: Burrow) -> AttachmentStore {
        let key = ObjectIdentifier(burrow)
        if let known = attachmentStores[key] { return known }
        let store = AttachmentStore(burrow: burrow, folder: services.system.storage.folder(.attachments))
        attachmentStores[key] = store
        return store
    }

    /// What friends are playing now, read once per Burrow for every page that shows it.
    public func playing(on burrow: Burrow) -> FriendsPlaying {
        let key = ObjectIdentifier(burrow)
        if let known = playingFriends[key] { return known }
        let playing = FriendsPlaying(burrow: burrow)
        playingFriends[key] = playing
        return playing
    }

    public func settings(for title: TitleID?) -> SettingsModel {
        SettingsModel(title: title, services: services)
    }

    public func buildHostActivity() -> BuildHostActivityModel? {
        services.thisMac.map { BuildHostActivityModel(host: $0) }
    }

    /// The amiibo collection as settings keeps it, outside any game.
    public func amiibo() -> AmiiboModel? {
        services.amiibo.map { AmiiboModel(title: nil, library: $0, games: services.library) }
    }

    public func systemFiles() -> SystemFilesModel? {
        services.systemFiles.map { SystemFilesModel(files: $0) }
    }

    public func network(on burrow: Burrow) -> NetworkModel {
        NetworkModel(burrow: burrow)
    }

    public func devices(on burrow: Burrow) -> DevicesModel {
        DevicesModel(burrow: burrow)
    }

    public func buildHosts(on burrow: Burrow) -> BuildHostsModel {
        BuildHostsModel(burrow: burrow, services: services)
    }

    public func addGame() -> AddGameModel {
        AddGameModel(services: services)
    }
}
