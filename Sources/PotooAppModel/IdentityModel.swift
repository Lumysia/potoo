import Foundation
import Observation
import PotooBurrow
import PotooInterface
import class BurrowCore.Burrow
import enum BurrowCore.BurrowError
import protocol BurrowCore.Linking
import enum BurrowCore.LinkingStep
import enum BurrowCore.Opened
import struct BurrowCore.Profile
import struct BurrowCore.RecoveryPhrase
import protocol BurrowCore.Setup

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

    /// An action under way, from the tap until its result or the next step shows.
    public enum Work: Hashable, Sendable {
        case create
        case link
        case recover
    }

    /// Why setting up an identity didn't finish.
    public enum Failure: Hashable, Sendable {
        /// The words are no recovery phrase, or one that belongs to nobody.
        case wrongPhrase
        case burrow(BurrowError)
        /// This device couldn't keep the identity.
        case device(Reason)
    }

    public private(set) var burrow: Burrow?
    public private(set) var step: Step?
    public private(set) var working: Work?
    public var failure: Failure?
    /// The player on this device who already has the identity just linked or recovered; the
    /// copy made for this player is forgotten again, since one person plays here as one player.
    public var conflict: Player?

    public var isWorking: Bool { working != nil }

    /// Whether the sheet may close now: never while the recovery phrase shows, and never in the
    /// middle of creating or recovering, which would leave an identity behind the sheet's back.
    /// Waiting for another device to link can always be cancelled.
    public var canCancel: Bool {
        if case .saveRecoveryPhrase = step { return false }
        return working == nil || working == .link
    }

    private let setup: (any Setup)?
    private let players: any Players
    public let player: Player
    private var linking: LinkAttempt?
    private var resume: AppRoute?
    private var finish: (AppRoute?) -> Void = { _ in }

    public init(opened: Opened, players: any Players, player: Player) {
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
        await work(.create) { () async throws(BurrowError) in
            let identity = try await setup.create(Profile(name: name, avatar: player.avatar.photo?.file, appFields: [PlayerAvatar.profileField: player.avatar.profileValue]), deviceName: deviceName)
            guard await claim(identity.burrow) else { return }
            step = .saveRecoveryPhrase(identity.recoveryPhrase.words)
        }
    }

    public func confirmRecoveryPhraseSaved() {
        complete()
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

    /// Makes the identity this player's. When another player here already has it, this copy is
    /// forgotten and the player stays local.
    private func claim(_ burrow: Burrow) async -> Bool {
        let person = PersonID(burrow.identity.me.description)
        do {
            try await players.setIdentity(person, of: player.id)
            self.burrow = burrow
            return true
        } catch {
            conflict = (try? await players.all())?.first { $0.person == person && $0.id != player.id }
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
