import BurrowCore
import Foundation
import Observation
import PotooBurrow
import PotooInterface

@Observable
public final class IdentityModel: Identifiable {
    public enum Step: Hashable, Sendable {
        case choose
        case saveRecoveryPhrase([String])
        case showLinkCode(qr: Data, shortCode: String)
        case compareWords([String], confirmed: Bool)
        case waitingForKeeper(String)
        case catchingUp
        case recover
    }

    public enum Work: Hashable, Sendable {
        case create
        case link
        case recover
    }

    public enum Failure: Hashable, Sendable {
        case wrongPhrase
        case burrow(BurrowError)
        case device(Reason)
    }

    public var burrow: Burrow? { brought ?? opening?.ready }
    public private(set) var step: Step?
    public private(set) var working: Work?
    public var failure: Failure?
    public var conflict: Player?

    public var isWorking: Bool { working != nil }

    public var canCancel: Bool {
        if case .saveRecoveryPhrase = step { return false }
        if step == .catchingUp, linking != nil { return false }
        return working == nil || working == .link
    }

    private var brought: Burrow?
    private let opening: BurrowOpening?
    private let given: (any Setup)?
    private let players: any Players
    public let player: PlayerID
    private let newcomer: Newcomer?
    private var linking: LinkAttempt?
    private var resume: AppRoute?
    private var finish: (AppRoute?) -> Void = { _ in }
    private var giveUp: () -> Void = {}
    private var stopping: Task<Void, Never>?

    /// Who a player added with their identity is until the identity says it.
    struct Newcomer {
        let name: String
        let avatar: PlayerAvatar
    }

    public init(opening: BurrowOpening, players: any Players, player: PlayerID) {
        self.players = players
        self.player = player
        self.opening = opening
        newcomer = nil
        given = nil
    }

    init(adding newcomer: Newcomer, as player: PlayerID, setup: any Setup, players: any Players) {
        self.players = players
        self.player = player
        self.newcomer = newcomer
        given = setup
        opening = nil
    }

    private var setup: (any Setup)? {
        if let given { return given }
        if case .needsSetup(let setup)? = opening?.opened { return setup }
        return nil
    }

    public var isOnline: Bool { burrow != nil }

    /// Whether it is known if the player has an identity.
    public var isSettled: Bool { opening.map { $0.opened != nil } ?? true }

    /// Why the identity couldn't be opened.
    public var openingFailure: Reason? { opening?.failure }

    public func openAgain() async {
        await opening?.tryAgain()
        await showUnsavedRecoveryPhrase()
    }

    /// Whether what waits on screen for the identity can also go on without it.
    public var canGoOn: Bool { opening?.canGoOn ?? false }

    public func stopWaiting(goingOn: Bool = false) {
        opening?.stopWaiting(goingOn: goingOn)
    }

    /// Returns the Burrow once it is open; nil without an identity or when it couldn't be opened.
    @discardableResult
    public func settled() async -> Burrow? {
        await opening?.settled()
        return burrow
    }

    /// Whether the identity belongs to a player's part of the app that is opened again once it is done.
    var isBeingSetUp: Bool { setup != nil }

    /// Whether this adds a player instead of giving the open one an identity.
    public var addsPlayer: Bool { newcomer != nil }

    public func onFinish(_ finish: @escaping (AppRoute?) -> Void) {
        self.finish = finish
    }

    func onGiveUp(_ giveUp: @escaping () -> Void) {
        self.giveUp = giveUp
    }

    /// Returns once nothing of a cancelled setup runs any more.
    func stopped() async {
        await stopping?.value
    }

    public func begin(resuming route: AppRoute? = nil) {
        guard isSettled else { return }
        resume = route
        failure = nil
        step = .choose
    }

    public func create(name: String, deviceName: String) async {
        guard let setup else { return }
        let avatar: PlayerAvatar
        do throws(Reason) {
            avatar = try await startingAvatar()
        } catch {
            failure = .device(error)
            return
        }
        await work(.create) { () async throws(BurrowError) in
            let identity = try await setup.create(Profile(name: name, avatar: avatar.photo?.file, appFields: [PlayerAvatar.profileField: avatar.profileValue]), deviceName: deviceName)
            guard await claim(identity.burrow) else { return }
            step = .saveRecoveryPhrase(identity.recoveryPhrase.words)
        }
    }

    public func showUnsavedRecoveryPhrase() async {
        guard let burrow = await settled(), step == nil else { return }
        let unsaved = await outcome { () async throws(BurrowError) in try await burrow.identity.unsavedRecoveryPhrase() }
        guard step == nil, case .success(let phrase?) = unsaved else { return }
        step = .saveRecoveryPhrase(phrase.words)
    }

    public func confirmRecoveryPhraseSaved() async {
        guard let burrow else { return }
        let confirmed = await outcome { () async throws(BurrowError) in try await burrow.identity.confirmRecoveryPhraseSaved() }
        if case .failure(let error) = confirmed {
            failure = .burrow(error)
        } else if setup == nil {
            step = nil
        } else {
            complete()
        }
    }

    public func link(deviceName: String) async {
        guard let setup else { return }
        let attempt = LinkAttempt(setup.link(deviceName: deviceName))
        linking = attempt
        working = .link
        defer {
            if linking === attempt { (linking, working) = (nil, nil) }
            attempt.end()
        }
        do {
            for try await step in attempt.linking.steps {
                if case .ready(let burrow) = step {
                    guard linking === attempt else {
                        await discard(burrow)
                        continue
                    }
                    if await claim(burrow) { complete() } else { self.step = .choose }
                    continue
                }
                guard linking === attempt else { continue }
                working = nil
                switch step {
                case .showCode(let code): self.step = .showLinkCode(qr: code.bytes, shortCode: code.shortCode)
                case .compare(let words): self.step = .compareWords(words, confirmed: false)
                case .waitingForKeeper(let keeper): self.step = .waitingForKeeper(keeper)
                case .catchingUp: self.step = .catchingUp
                case .linked, .ready: break
                }
            }
        } catch {
            if linking === attempt { failure = (error as? BurrowError).map(Failure.burrow) ?? .device(Reason(error)) }
        }
    }

    public func confirmWords(match: Bool) async {
        if match, case .compareWords(let words, _) = step { step = .compareWords(words, confirmed: true) }
        await linking?.linking.confirm(wordsMatch: match)
        if !match { cancel() }
    }

    public func showRecovery() {
        step = .recover
    }

    public func recover(phrase text: String, deviceName: String) async {
        guard let setup else { return }
        guard let phrase = RecoveryPhrase(text) else {
            failure = .wrongPhrase
            return
        }
        await work(.recover) { () async throws(BurrowError) in
            guard await isFree(PersonRef(phrase.person)) else { return }
            if await claim(try await setup.recover(phrase, deviceName: deviceName)) { complete() }
        }
        if failure == .burrow(.notFound) || failure == .burrow(.invalid) { failure = .wrongPhrase }
    }

    public func cancel() {
        if let attempt = linking {
            stopping = Task {
                await attempt.linking.cancel()
                await attempt.ended()
            }
        }
        (linking, working) = (nil, nil)
        step = nil
        resume = nil
        giveUp()
    }

    private func startingAvatar() async throws(Reason) -> PlayerAvatar {
        if let newcomer { return newcomer.avatar }
        guard let current = try await players.all().first(where: { $0.id == player }) else { throw .unexpected }
        return current.avatar
    }

    /// Asked before a recovery goes online: it starts a new device list, so an identity another
    /// player here uses would lose all its devices, this one included.
    private func isFree(_ person: PersonRef) async -> Bool {
        do throws(Reason) {
            conflict = try await holder(of: person)
            return conflict == nil
        } catch {
            failure = .device(error)
            return false
        }
    }

    private func holder(of person: PersonRef) async throws(Reason) -> Player? {
        try await players.all().first { $0.person == person && $0.id != player }
    }

    private func claim(_ burrow: Burrow) async -> Bool {
        let person = PersonRef(burrow.identity.me)
        do throws(Reason) {
            if let newcomer {
                let profile = await burrow.identity.myProfile()
                _ = try await players.add(player, name: Player.name(profile.name) ?? newcomer.name, avatar: PlayerAvatar(of: profile) ?? newcomer.avatar, person: person)
            } else {
                try await players.setIdentity(person, of: player)
            }
            brought = burrow
            return true
        } catch {
            conflict = try? await holder(of: person)
            await discard(burrow)
            if conflict == nil { failure = .device(error) }
            return false
        }
    }

    private func discard(_ burrow: Burrow) async {
        _ = try? await burrow.identity.forgetThisDevice()
        await burrow.close()
    }

    private func complete() {
        step = nil
        let route = resume
        resume = nil
        finish(route)
    }

    private func work(function: String = #function, _ kind: Work, _ action: () async throws(BurrowError) -> Void) async {
        working = kind
        defer { working = nil }
        if case .failure(let error) = await outcome(function: function, action) { failure = .burrow(error) }
    }
}

private final class LinkAttempt {
    let linking: any Linking
    private let running: AsyncStream<Never>
    private let finish: AsyncStream<Never>.Continuation

    init(_ linking: any Linking) {
        self.linking = linking
        (running, finish) = AsyncStream.makeStream()
    }

    func end() {
        finish.finish()
    }

    func ended() async {
        for await _ in running {}
    }
}
