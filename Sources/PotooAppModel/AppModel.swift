import BurrowCore
import Foundation
import Observation
import PotooBurrow
import PotooInterface

nonisolated public enum FriendsDestination: Hashable, Sendable {
    case chat(Scope)
    case requests
    case blocked
}

/// Where a running call stands in Potoo's window. It is one place at a time.
nonisolated public enum CallSurface: Hashable, Sendable {
    /// At the top of the call's own chat, while that is open.
    case chat
    /// In the bar that every page shares.
    case bar
}

@Observable
public final class AppModel {
    public var section = AppSection.home
    public var paths: [AppSection: [LibraryDestination]] = [:]
    public var featured: TitleID?
    static let recentGameCount = 6

    private var opened: AppPresentation?
    public var friendsDestination: FriendsDestination? {
        didSet {
            if let messageToShow, friendsDestination != .chat(messageToShow.scope) { self.messageToShow = nil }
        }
    }
    public var callSurface: CallSurface? {
        guard let call = calls?.call else { return nil }
        guard section == .friends, let scope = call.scope, friendsDestination == .chat(scope) else { return .bar }
        return .chat
    }

    public var momentToShow: MomentID?
    public var messageToShow: FoundMessage?
    public let library: LibraryModel
    public let gameFiles: GameFilesModel
    public let downloads: DownloadsModel
    public let play: PlayModel
    public let identity: IdentityModel
    public let recoveryPhrase: RecoveryPhraseModel
    public let services: AppServices
    public let hostPeople: BuildHostPeople
    public let saveImport: SaveImportModel
    /// Nil for a player without an online identity, whose saves stay on this device.
    public let saveSync: SaveSyncModel?
    public let appearance: AppearanceModel
    public let permissions: PermissionsModel
    public let gameSigning: GameSigningModel?
    public let notices: Notices
    /// Nil where this copy can't take part in calls.
    public let calls: CallModel?
    public let callTests: CallTests
    public let connectionTestAnswers: ConnectionTestAnswers
    public let bells: BellWays
    private let networkOptions = NetworkOptionChanges()
    public let ringing: OwnRinging
    public let handingOver: HandingOver
    public let connection: Connection
    public var reopen: ((AppRoute?) -> Void)?
    /// Whether the setup guide is on screen, which shows what would be presented here itself.
    public var isGuided: () -> Bool = { false }
    @ObservationIgnored private var attachmentStores: [ObjectIdentifier: AttachmentStore] = [:]
    @ObservationIgnored private var playingFriends: [ObjectIdentifier: FriendsPlaying] = [:]
    private let followingDownloads: Task<Void, Never>
    @ObservationIgnored private var waitingToOpen: Task<Void, Never>?

    public init(services: AppServices) {
        self.services = services
        hostPeople = BuildHostPeople(builds: services.buildClient)
        let library = LibraryModel(services: services)
        gameFiles = GameFilesModel(services: services)
        self.library = library
        gameSigning = services.gameSigning.map { GameSigningModel(signing: $0) { await library.reload() } }
        let downloads = DownloadsModel(services: services)
        self.downloads = downloads
        followingDownloads = Task { await downloads.follow() }
        play = PlayModel(services: services)
        saveImport = SaveImportModel(services: services)
        saveSync = services.saveSync.map { SaveSyncModel(sync: $0) }
        appearance = AppearanceModel(settings: services.settings)
        permissions = PermissionsModel(services.system.permissions)
        identity = IdentityModel(opening: services.burrow, players: services.players, player: services.player)
        recoveryPhrase = RecoveryPhraseModel(identity: identity, owner: services.system.owner)
        bells = BellWays(identity: identity, services: services, options: networkOptions)
        ringing = OwnRinging(identity: identity, services: services)
        notices = Notices(identity: identity, library: library, play: play, ringing: ringing, services: services)
        calls = services.voice.map { CallModel(voice: $0, games: services.sharing, sessions: services.sessions) }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        callTests = CallTests(sound: services.soundTesting, app: version, device: services.system.device.device) { [calls, play] in calls?.call != nil || play.now?.isRunning == true }
        connectionTestAnswers = ConnectionTestAnswers(identity: identity) { [play] in play.now?.isRunning == true }
        handingOver = HandingOver(identity: identity, notices: notices, hostPeople: hostPeople)
        connection = Connection(device: services.system.device)
        identity.onFinish { [weak self] route in
            guard let self else { return }
            if let reopen { reopen(route) } else if let route { open(route) }
        }
        Task { [identity] in await identity.showUnsavedRecoveryPhrase() }
        Task { [identity, saveSync] in
            await saveSync?.reload()
            await identity.settled()
            await saveSync?.reload()
        }
    }

    public var presented: AppPresentation? {
        if isGuided() { return nil }
        if services.burrow.isWaitShown { return .identityOpening }
        if let panel = play.panel { return .play(panel) }
        if identity.step != nil, opened != .me { return .identity }
        return opened
    }

    public func showsDownloads(in section: AppSection) -> Bool {
        !downloads.tasks.isEmpty || !library.updates.isEmpty || presented == .downloads(section)
    }

    public func present(_ presentation: AppPresentation) {
        opened = presentation
    }

    public func dismiss(_ presentation: AppPresentation) {
        guard presentation == presented else { return }
        switch presentation {
        case .play: play.closePanel()
        case .identity: identity.cancel()
        case .identityOpening: identity.stopWaiting()
        default: opened = nil
        }
    }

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

    public func open(_ url: URL) {
        if CertificateLink.isCertificate(url) {
            guard let gameSigning else { return }
            if !gameSigning.isOnScreen { present(.gameSigning) }
            Task { await gameSigning.receive(url) }
            return
        }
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

    private func leadsSomewhere(_ route: AppRoute) -> Bool {
        switch route {
        case .bell: bells.isOffered
        case .section, .me, .game, .buildHosts, .addBuildHost, .downloads, .addFriend, .newMoment, .devices, .moment, .play, .join, .friend, .chat, .groupChat, .room: true
        }
    }

    public var friendsBadge: Int {
        identity.burrow?.waitingCount ?? 0
    }

    public func open(_ route: AppRoute) {
        guard leadsSomewhere(route) else { return }
        guard identity.isOnline || !route.needsOnlineIdentity else {
            if identity.isSettled { identity.begin(resuming: route) } else { wait(toOpen: route) }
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
        case .buildHosts:
            section = .library
            present(.buildHosts)
        case .addFriend(let code):
            section = .friends
            present(.addFriend(code))
        case .addBuildHost(let code):
            section = .library
            present(.addBuildHost(code))
        case .bell:
            present(.bell)
        case .devices:
            present(.devices)
        case .moment(let moment):
            if case .profile = opened { opened = nil }
            section = .activity
            momentToShow = moment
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
            guard let id = PersonID(person) else { return }
            show(.pair(id))
        case .groupChat(let group):
            guard let id = GroupID(group) else { return }
            show(.group(id))
        case .room(let room):
            Task { await play.showRoom(room) }
        }
    }

    /// Shows the page that says the identity still opens, or why it couldn't, and goes on from there
    /// once it has.
    private func wait(toOpen route: AppRoute) {
        switch route {
        case .moment, .newMoment: section = .activity
        default: section = .friends
        }
        opened = nil
        waitingToOpen?.cancel()
        waitingToOpen = Task { [weak self, identity] in
            for await isSettled in Observations({ identity.isSettled }) where isSettled { break }
            guard !Task.isCancelled else { return }
            self?.open(route)
        }
    }

    public func show(_ found: FoundMessage) {
        show(found.scope)
        messageToShow = found
    }

    private func show(_ chat: Scope) {
        if case .profile = opened { opened = nil }
        section = .friends
        friendsDestination = .chat(chat)
    }

    public func playTogether(_ title: TitleID, inviting chat: InviteChat? = nil) async {
        let page = opened
        await play.playTogether(title, inviting: chat)
        if opened == page, play.failure == nil { opened = nil }
    }

    public func gamesToPlayTogether() async -> (recent: [Game], others: [Game]) {
        let games = await play.playableTogether(library.games)
        let played = games.filter { $0.lastPlayed != nil }.sorted { ($0.lastPlayed ?? .distantPast) > ($1.lastPlayed ?? .distantPast) }
        let recent = Array(played.prefix(Self.recentGameCount))
        let others = games.filter { game in !recent.contains { $0.id == game.id } }
        return (recent, others.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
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

    public var currentGame: Game? {
        let title: TitleID? = switch section {
        case .home: paths[section]?.last?.title ?? featured
        case .library: paths[section]?.last?.title ?? library.selectedGame?.id
        case .friends, .activity: paths[section]?.last?.title
        }
        return title.flatMap { title in library.games.first { $0.id == title } }
    }

    public func push(_ destination: LibraryDestination) {
        paths[section, default: []].append(destination)
    }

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
        waitingToOpen?.cancel()
    }

    public func run() async {
        async let library: Void = library.follow()
        async let overlay: Void = play.followOverlay()
        async let now: Void = play.followNow()
        async let imports: Void = saveImport.pickUp()
        async let appearance: Void = appearance.follow()
        async let earlierPosts: Void = EarlierPosts(identity: identity, hosts: hostPeople).follow()
        async let alerts: Void = notices.follow()
        async let mods: Void = services.followMods()
        async let unsent: Void = handingOver.follow()
        async let connection: Void = connection.follow()
        async let calls: Void? = calls?.follow()
        async let tests: Void = connectionTestAnswers.follow()
        _ = await (library, overlay, now, imports, appearance, earlierPosts, alerts, mods, unsent, connection, calls, tests)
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
        FriendsModel(burrow: burrow, services: services, attachments: attachments(on: burrow), playing: playing(on: burrow), hosts: hostPeople, connection: connection)
    }

    public func profile(of person: PersonRef, on burrow: Burrow) -> FriendProfileModel {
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
        let store = AttachmentStore(files: burrow.files, folder: services.system.storage.folder(.attachments))
        attachmentStores[key] = store
        return store
    }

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

    public func amiibo() -> AmiiboModel? {
        services.amiibo.map { AmiiboModel(title: nil, library: $0, games: services.library) }
    }

    public func systemFiles() -> SystemFilesModel? {
        services.systemFiles.map { SystemFilesModel(files: $0) }
    }

    public func network(on burrow: Burrow) -> NetworkModel {
        NetworkModel(burrow: burrow, options: networkOptions)
    }

    public func devices(on burrow: Burrow) -> DevicesModel {
        DevicesModel(burrow: burrow, owner: services.system.owner)
    }

    public func buildHosts(on burrow: Burrow) -> BuildHostsModel {
        BuildHostsModel(burrow: burrow, services: services)
    }

    public func notifications() -> NotificationsModel {
        NotificationsModel(services: services)
    }

    public func addGame() -> AddGameModel {
        AddGameModel(services: services)
    }
}
