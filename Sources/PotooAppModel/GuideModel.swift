import BurrowCore
import Foundation
import Observation
import PotooInterface

/// The guide a device is set up with. It stays while a finished identity replaces the open
/// player's part of the app, and takes the new one over.
@Observable
public final class GuideModel: Identifiable {
    /// What the pages show, made from the open player's part of the app.
    public struct Parts {
        public let app: AppModel
        public let hosts: BuildHostsModel?
        public let systemFiles: SystemFilesModel?
        public let games: AddGameModel
        public let notifications: NotificationsModel

        init(_ app: AppModel) {
            self.app = app
            hosts = app.identity.burrow.flatMap(app.buildHosts)
            systemFiles = app.systemFiles()
            games = app.addGame()
            notifications = app.notifications()
        }
    }

    /// Whether the player asked to see it again: it then shows every page and stores nothing.
    public let isReplay: Bool
    public private(set) var parts: Parts
    public private(set) var path: [GuidePage] = []
    /// A build host's code from a link, for the page that adds one.
    public var hostCode: FriendCode?

    private let order: [GuidePage]
    private let save: (GuideProgress) -> Void
    private let end: () -> Void
    private var progress: GuideProgress
    private var isBringingIdentity = false
    private var isMoving = false
    @ObservationIgnored private var following: Task<Void, Never>?

    init(_ app: AppModel, resuming progress: GuideProgress?, save: @escaping (GuideProgress) -> Void, end: @escaping () -> Void) {
        parts = Parts(app)
        order = GuidePage.order(on: app.services.system.device.device.deviceClass)
        isReplay = progress == nil
        self.progress = progress ?? .inUse
        self.save = save
        self.end = end
    }

    deinit {
        following?.cancel()
    }

    public var page: GuidePage { path.last ?? .welcome }

    /// How far along the guide is, from 0 to 1. Pages it passes over count as done.
    public var fraction: Double {
        let page = page == .bringIdentity ? .start : page
        return Double(order.firstIndex(of: page) ?? 0) / Double(order.count - 1)
    }

    public var canGoBack: Bool {
        parts.app.identity.canCancel && page != .recoveryPhrase
    }

    /// Whether going on now leaves this page's step for later.
    public var leavesUndone: Bool { facts.leavesUndone(page) }

    /// Whether this Mac builds games but has no engine to build a first one with.
    public var lacksEngine: Bool {
        guard let mac = parts.hosts?.thisMac, mac.isOn else { return false }
        return !mac.engines.contains { $0.current != nil }
    }

    /// The steps that were passed and can be done from the last page.
    public var undone: [GuidePage] {
        order.filter { facts.applies($0) && facts.leavesUndone($0) }
    }

    var facts: GuideFacts {
        let app = parts.app
        var facts = GuideFacts()
        facts.isOnline = app.identity.isOnline && !app.identity.isBeingSetUp
        facts.isBringingIdentity = isBringingIdentity
        facts.usesBuildHosts = app.usesBuildHosts
        if case .saveRecoveryPhrase = app.identity.step { facts.holdsUnsavedPhrase = true }
        if let hosts = parts.hosts {
            facts.isBuildHost = hosts.thisMac?.isOn == true
            facts.hasBuildHost = facts.isBuildHost || !hosts.hosts.isEmpty || !hosts.folders.isEmpty
            if let engines = hosts.thisMac?.engines.filter({ $0.setting != .off }) {
                facts.enginesNeedHelp = engines.isEmpty || engines.contains { $0.engine.problem.map { $0.code != Reason.consoleKeysNeeded.code } ?? false }
                facts.enginesAreReady = !engines.isEmpty && engines.allSatisfy { $0.current != nil && $0.engine.problem == nil }
            }
            facts.hasAskedHost = !hosts.waiting.isEmpty
            facts.hasGameFolders = hosts.thisMac?.folders?.games.isEmpty == false
        }
        if let files = parts.systemFiles?.state { facts.hasConsoleFiles = files.hasKeys && files.hasSystemData }
        if let signing = app.gameSigning {
            facts.signingIsRequired = signing.state.isRequired
            facts.canSign = signing.state.certificate != nil && signing.state.problem == nil
            if signing.locked != nil || signing.failure != nil { facts.pending.insert(.gameSigning) }
        }
        if let sync = app.saveSync {
            facts.canSyncSaves = true
            facts.saveSyncNeedsPerson = sync.needsPerson && !sync.isWorking
        }
        if hostCode != nil { facts.pending.insert(.buildHost) }
        facts.hasGames = !parts.games.owned.isEmpty
        facts.noticesAreDecided = parts.notifications.permission != .undecided
        facts.hasAccent = app.appearance.accent != .system
        return facts
    }

    /// Keeps what the pages show up to date while the guide is on screen.
    public func follow() async {
        let parts = parts
        async let hosts: Void? = parts.hosts?.follow()
        async let games: Void = parts.games.follow()
        async let notifications: Void = parts.notifications.follow()
        _ = await (hosts, games, notifications)
    }

    /// Goes on from the page on screen: to the next one that applies here and, on a first run,
    /// isn't settled yet.
    public func proceed() async {
        guard !isMoving else { return }
        isMoving = true
        defer { isMoving = false }
        let leaving = page
        await load()
        guard page == leaving else { return }
        guard leaving != .last else { return finish() }
        if leaving == .notifications, !isReplay { progress.asksForNotices = facts.noticesAreDecided }
        go(to: next(after: leaving))
    }

    /// Goes back to the page the player swiped or tapped to.
    public func goBack(to path: [GuidePage]) {
        guard path.count < self.path.count, self.path.starts(with: path), canGoBack else { return }
        let leaving = page
        self.path = path
        if leaving == .bringIdentity { stopBringing() }
        keep()
    }

    /// Opens one of the steps left undone.
    public func open(_ page: GuidePage) {
        guard facts.applies(page), page != self.page else { return }
        go(to: page)
    }

    public func bringIdentity(recovering: Bool = false) {
        guard page == .start else { return }
        isBringingIdentity = true
        parts.app.identity.begin()
        if recovering { parts.app.identity.showRecovery() }
        path.append(.bringIdentity)
    }

    /// Goes back to where the identity was asked for once one from elsewhere couldn't be brought,
    /// unless the phrase on screen can be corrected.
    public func bringingFailed() {
        guard page == .bringIdentity, parts.app.identity.step != .recover else { return }
        goBack(to: path.dropLast())
    }

    public func finish() {
        progress.standing = .finished
        progress.page = nil
        keep()
        end()
    }

    public func finishLater() {
        if isBringingIdentity { stopBringing() }
        progress.standing = .later
        progress.page = stored.rawValue
        keep()
        end()
    }

    /// Takes over the open player's part of the app: the first time, or because it was opened
    /// again with the identity the guide set up or with its games in another place.
    func adopt(_ app: AppModel) async {
        if app !== parts.app { parts = Parts(app) }
        await app.identity.showUnsavedRecoveryPhrase()
        await load()
        if following == nil { resume() } else { settle() }
        follow(app.identity)
    }

    /// Takes what a link brings if one of the pages is for it.
    func take(_ url: URL) -> Bool {
        if CertificateLink.isCertificate(url) {
            guard let signing = parts.app.gameSigning else { return true }
            Task { await signing.receive(url) }
            return true
        }
        guard !url.isFileURL, case .addBuildHost(let code)? = try? AppRoute(url: url) else { return false }
        if parts.app.usesBuildHosts { hostCode = code }
        return true
    }

    private func resume() {
        guard let page = progress.page.flatMap(GuidePage.init), page != .welcome else { return }
        path = [facts.applies(page) && !facts.isSettled(page) ? page : next(after: page)]
        keep()
    }

    private func load() async {
        let parts = parts
        await parts.hosts?.reload()
        await parts.hosts?.thisMac?.reload()
        await parts.systemFiles?.reload()
        await parts.games.reload()
        await parts.notifications.reload()
        await parts.app.gameSigning?.reload()
    }

    private func next(after page: GuidePage) -> GuidePage {
        let all = GuidePage.allCases, facts = facts
        let later = all[(all.firstIndex(of: page)! + 1)...]
        return later.first { order.contains($0) && facts.applies($0) && (isReplay || !facts.isSettled($0)) } ?? .last
    }

    private func go(to page: GuidePage) {
        path.append(page)
        settle()
        keep()
    }

    /// Takes the pages out of the way back that mean nothing any more, and leaves the one on
    /// screen for the next if it is among them.
    private func settle() {
        let shown = page, facts = facts
        path.removeAll { !facts.applies($0) }
        if facts.isOnline { isBringingIdentity = false }
        if !facts.applies(shown) { path.append(next(after: shown)) }
        keep()
    }

    private func stopBringing() {
        isBringingIdentity = false
        parts.app.identity.cancel()
    }

    private func follow(_ identity: IdentityModel) {
        following?.cancel()
        following = Task { [weak self] in
            for await step in Observations({ identity.step }) {
                guard let self, self.parts.app.identity === identity else { return }
                self.follow(step, of: identity)
            }
        }
    }

    private func follow(_ step: IdentityModel.Step?, of identity: IdentityModel) {
        switch step {
        case .saveRecoveryPhrase:
            if page != .recoveryPhrase { go(to: .recoveryPhrase) }
        case nil:
            if page == .recoveryPhrase, !identity.isBeingSetUp { settle() }
            if page == .bringIdentity, !identity.isOnline {
                isBringingIdentity = false
                path.removeLast()
            }
        default:
            break
        }
    }

    private var stored: GuidePage { page == .bringIdentity ? .start : page }

    private func keep() {
        guard !isReplay else { return }
        if progress.standing == .open { progress.page = stored == .welcome ? nil : stored.rawValue }
        save(progress)
    }
}
