import BurrowCore
import Foundation
import Observation
import PotooBurrow
import PotooInterface

@Observable
public final class IdentityModel {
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

    public private(set) var burrow: Burrow?
    public private(set) var step: Step?
    public private(set) var working: Work?
    public var failure: Failure?
    public var conflict: Player?

    public var isWorking: Bool { working != nil }

    /// Closing while creating or recovering would leave an identity behind the sheet's back.
    public var canCancel: Bool {
        if case .saveRecoveryPhrase = step { return false }
        return working == nil || working == .link
    }

    private let setup: (any Setup)?
    private let players: any Players
    public let player: PlayerID
    private var linking: LinkAttempt?
    private var resume: AppRoute?
    private var finish: (AppRoute?) -> Void = { _ in }

    public init(opened: Opened, players: any Players, player: PlayerID) {
        self.players = players
        self.player = player
        switch opened {
        case .ready(let burrow):
            self.burrow = burrow
            setup = nil
        case .needsSetup(let setup):
            burrow = nil
            self.setup = setup
        }
    }

    public var isOnline: Bool { burrow != nil }

    public func onFinish(_ finish: @escaping (AppRoute?) -> Void) {
        self.finish = finish
    }

    public func begin(resuming route: AppRoute? = nil) {
        resume = route
        failure = nil
        step = .choose
    }

    public func create(name: String, deviceName: String) async {
        guard let setup else { return }
        let avatar: PlayerAvatar
        do throws(Reason) {
            guard let current = try await players.all().first(where: { $0.id == player }) else { throw Reason.unexpected }
            avatar = current.avatar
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
        guard step == nil, let burrow else { return }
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
        defer { if linking === attempt { (linking, working) = (nil, nil) } }
        do {
            for try await step in attempt.linking.steps {
                if case .ready(let burrow) = step {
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
            if await claim(try await setup.recover(phrase, deviceName: deviceName)) { complete() }
        }
        if failure == .burrow(.notFound) || failure == .burrow(.invalid) { failure = .wrongPhrase }
    }

    public func cancel() {
        let attempt = linking
        Task { await attempt?.linking.cancel() }
        (linking, working) = (nil, nil)
        step = nil
        resume = nil
    }

    private func claim(_ burrow: Burrow) async -> Bool {
        let person = PersonRef(burrow.identity.me)
        do {
            try await players.setIdentity(person, of: player)
            self.burrow = burrow
            return true
        } catch {
            conflict = (try? await players.all())?.first { $0.person == person && $0.id != player }
            _ = try? await burrow.identity.forgetThisDevice()
            await burrow.close()
            if conflict == nil { failure = .device(Reason(error)) }
            return false
        }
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

    init(_ linking: any Linking) {
        self.linking = linking
    }
}
