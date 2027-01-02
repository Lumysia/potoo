import Foundation
import PotooInterface
import Synchronization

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

    public var takesCertificates: Bool { app.team != nil }

    public func prepare(_ game: GameBundle) throws(Reason) {
        let identity: SigningIdentity?
        do {
            identity = try usable()
        } catch {
            guard !isRequired else { return }
            identity = nil
        }
        guard isRequired else {
            guard !game.isSigned(by: identity) else { return }
            Log("signing").attempt("sign") { try game.sign(by: identity, at: now()) }
            return
        }
        guard !game.isSigned(by: identity, as: app.identifier) else { return }
        try game.sign(by: identity, as: app.identifier, at: now())
    }

    public func blocker(of game: GameBundle) -> Reason? {
        guard isRequired else { return nil }
        do {
            _ = try usable()
            return nil
        } catch {
            return isTrusted(game) ? nil : error
        }
    }

    private func isTrusted(_ game: GameBundle) -> Bool {
        guard game.team != nil, game.team == app.team else { return false }
        return game.certificates.contains { $0.team == app.team && app.refusal(of: $0, at: now()) == nil }
    }

    private var signer: SigningCertificate? { app.signer.map { SigningCertificate($0) } }

    public func state() async -> GameSigningState {
        do {
            let identity = try kept()
            return GameSigningState(isRequired: isRequired, app: signer, certificate: identity.map { SigningCertificate($0.certificate) }, problem: identity.flatMap { app.refusal(of: $0.certificate, at: now()) }, memory: app.memory)
        } catch {
            return GameSigningState(isRequired: isRequired, app: signer, problem: error, memory: app.memory)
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

    public func importCertificate(_ file: Data, password: String) async throws(Reason) {
        #if canImport(Darwin)
        try keep(try KeptIdentity(pkcs12: file, password: password))
        #else
        throw .unsupported
        #endif
    }

    #if canImport(Darwin)
    public func takeDelivered(from folder: URL) throws(Reason) -> Bool {
        let file = folder.appendingPathComponent("certificate.p12")
        guard let data = try? Data(contentsOf: file) else { return false }
        defer { try? FileManager.default.removeItem(at: folder) }
        let password = (try? String(contentsOf: folder.appendingPathComponent("password"), encoding: .utf8)) ?? ""
        try keep(try KeptIdentity(pkcs12: data, password: password.trimmingCharacters(in: .newlines)))
        return true
    }
    #endif
}

private extension SigningCertificate {
    init(_ certificate: Certificate) {
        self.init(name: certificate.name, team: certificate.team ?? "", expires: certificate.expires)
    }
}
