import Foundation
import PotooInterface
import Synchronization

/// Signs the games of this device as the app itself is signed. Where the system runs only such
/// code (`isRequired`) a game without a usable certificate stays as it came and says why it can't
/// start; elsewhere it gets an ad hoc signature.
public final class DeviceSigner: GameSigning {
    private enum Held {
        case unread
        case read(SigningIdentity?)
    }

    private let isRequired: Bool
    private let app: AppSignature
    private let vault: any IdentityVault
    private let now: @Sendable () -> Date
    private let held = Mutex(Held.unread)

    public init(isRequired: Bool, app: AppSignature, vault: any IdentityVault, now: @escaping @Sendable () -> Date = { Date() }) {
        self.isRequired = isRequired
        self.app = app
        self.vault = vault
        self.now = now
    }

    private func kept() throws(Reason) -> SigningIdentity? {
        guard app.team != nil else { return nil }
        let result: Result<SigningIdentity?, Reason> = held.withLock { held in
            if case .read(let identity) = held { return .success(identity) }
            return Result { () throws(Reason) in
                let identity = try vault.load().map { kept throws(Reason) in try self.identity(kept) }
                held = .read(identity)
                return identity
            }
        }
        return try result.get()
    }

    private func identity(_ kept: KeptIdentity) throws(Reason) -> SigningIdentity {
        try SigningIdentity(certificate: kept.certificate, key: kept.key, issuers: app.certificates + kept.issuers.compactMap(Certificate.init))
    }

    private func usable() throws(Reason) -> SigningIdentity {
        guard let identity = try kept() else { throw .signingCertificateNeeded }
        if let refusal = app.refusal(of: identity.certificate, at: now()) { throw refusal }
        return identity
    }

    /// Whether a certificate can be kept here at all: an ad hoc app has no Keychain of its own.
    public var takesCertificates: Bool { app.team != nil }

    /// Makes sure the code carries the signature this device needs now; it is left alone when it does.
    /// Where none is required, code that can't be signed stays as it came.
    public func prepare(_ game: GameBundle) throws(Reason) {
        let identity: SigningIdentity?
        do {
            identity = try usable()
        } catch {
            guard !isRequired else { return }
            identity = nil
        }
        guard !game.isSigned(by: identity) else { return }
        guard isRequired else {
            Log("signing").attempt("sign") { try game.sign(as: identity, at: now()) }
            return
        }
        try game.sign(as: identity, at: now())
    }

    /// Why the system wouldn't run the code, nil when it would, or will once it is prepared.
    public func blocker(of game: GameBundle) -> Reason? {
        guard isRequired else { return nil }
        do {
            _ = try usable()
            return nil
        } catch {
            return isTrusted(game) ? nil : error
        }
    }

    /// Code signed before it came here runs as long as its certificate is one the app may load.
    private func isTrusted(_ game: GameBundle) -> Bool {
        guard game.team != nil, game.team == app.team else { return false }
        return game.certificates.contains { $0.team == app.team && app.refusal(of: $0, at: now()) == nil }
    }

    public func state() async -> GameSigningState {
        do {
            let identity = try kept()
            let certificate = identity.map { SigningCertificate(name: $0.certificate.name, team: $0.certificate.team ?? "", expires: $0.certificate.expires) }
            return GameSigningState(isRequired: isRequired, certificate: certificate, problem: identity.flatMap { app.refusal(of: $0.certificate, at: now()) })
        } catch {
            return GameSigningState(isRequired: isRequired, problem: error)
        }
    }

    public func keep(_ kept: KeptIdentity) throws(Reason) {
        let identity = try identity(kept)
        if let refusal = app.refusal(of: identity.certificate, at: now()) { throw refusal }
        try vault.save(kept)
        held.withLock { $0 = .read(identity) }
    }

    public func removeCertificate() async throws(Reason) {
        try vault.remove()
        held.withLock { $0 = .read(nil) }
    }

    public func importCertificate(from file: URL, password: String) async throws(Reason) {
        #if canImport(Darwin)
        try read(file, password: password)
        #else
        throw .unsupported
        #endif
    }

    #if canImport(Darwin)
    private func read(_ file: URL, password: String) throws(Reason) {
        guard let data = try? Data(contentsOf: file) else { throw .signingCertificateUnreadable }
        try keep(try KeptIdentity(pkcs12: data, password: password))
    }

    /// Takes a certificate that whoever installed the app left for it: `certificate.p12` and
    /// `password` in `folder`. Both are deleted, whether or not they were of use.
    public func takeDelivered(from folder: URL) throws(Reason) -> Bool {
        let file = folder.appendingPathComponent("certificate.p12")
        guard FileManager.default.fileExists(atPath: file.path) else { return false }
        defer { try? FileManager.default.removeItem(at: folder) }
        let password = (try? String(contentsOf: folder.appendingPathComponent("password"), encoding: .utf8)) ?? ""
        try read(file, password: password.trimmingCharacters(in: .newlines))
        return true
    }
    #endif
}
