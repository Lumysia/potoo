import Foundation
import Observation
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
        case compareWords([String])
        case waitingForKeeper(String)
        case recover
    }

    public private(set) var burrow: Burrow?
    public private(set) var step: Step?
    public private(set) var isWorking = false
    public var failure: BurrowError?

    private let setup: (any Setup)?
    private var linking: (any Linking)?
    private var resume: AppRoute?
    private var finish: (AppRoute?) -> Void = { _ in }

    public init(opened: Opened?) {
        switch opened {
        case .ready(let burrow):
            self.burrow = burrow
            setup = nil
        case .needsSetup(let setup):
            burrow = nil
            self.setup = setup
        case nil:
            burrow = nil
            setup = nil
        }
    }

    public var isAvailable: Bool { burrow != nil || setup != nil }

    public var isOnline: Bool { burrow != nil }

    public func onFinish(_ finish: @escaping (AppRoute?) -> Void) {
        self.finish = finish
    }

    public func begin(resuming route: AppRoute? = nil) {
        guard isAvailable else { return }
        resume = route
        failure = nil
        step = .choose
    }

    public func create(name: String, deviceName: String) async {
        guard let setup else { return }
        await work { () async throws(BurrowError) in
            let identity = try await setup.create(Profile(name: name), deviceName: deviceName)
            burrow = identity.burrow
            step = .saveRecoveryPhrase(identity.recoveryPhrase.words)
        }
    }

    public func confirmRecoveryPhraseSaved() {
        complete()
    }

    public func link(deviceName: String) async {
        guard let setup else { return }
        let linking = setup.link(deviceName: deviceName)
        self.linking = linking
        do {
            for try await step in linking.steps {
                switch step {
                case .showCode(let code): self.step = .showLinkCode(qr: code.bytes, shortCode: code.shortCode)
                case .compare(let words): self.step = .compareWords(words)
                case .waitingForKeeper(let keeper): self.step = .waitingForKeeper(keeper)
                case .linked: break
                case .ready(let burrow):
                    self.burrow = burrow
                    complete()
                }
            }
        } catch let error as BurrowError {
            failure = error
        } catch {
            failure = .invalid
        }
        self.linking = nil
    }

    public func confirmWords(match: Bool) async {
        await linking?.confirm(wordsMatch: match)
        if !match { cancel() }
    }

    public func showRecovery() {
        step = .recover
    }

    public func recover(phrase text: String, deviceName: String) async {
        guard let setup else { return }
        guard let phrase = RecoveryPhrase(text) else {
            failure = .invalid
            return
        }
        await work { () async throws(BurrowError) in
            burrow = try await setup.recover(phrase, deviceName: deviceName)
            complete()
        }
    }

    public func cancel() {
        let linking = linking
        Task { await linking?.cancel() }
        self.linking = nil
        step = nil
        resume = nil
    }

    private func complete() {
        step = nil
        let route = resume
        resume = nil
        finish(route)
    }

    private func work(_ action: () async throws(BurrowError) -> Void) async {
        isWorking = true
        defer { isWorking = false }
        if case .failure(let error) = await outcome(action) { failure = error }
    }
}
