import Foundation
import PotooInterface
import Synchronization
import Testing
@testable import PotooSigning

private final class MemoryVault: IdentityVault {
    private let kept = Mutex<KeptIdentity?>(nil)
    var value: KeptIdentity? { kept.withLock { $0 } }
    func load() throws(Reason) -> KeptIdentity? { value }
    func save(_ identity: KeptIdentity) throws(Reason) { kept.withLock { $0 = identity } }
    func remove() throws(Reason) { kept.withLock { $0 = nil } }
}

@Suite struct DeviceSignerTests {
    private static let renewed = TestSigners()
    let signers = TestSigners.shared
    private let vault = MemoryVault()

    private func signer(required: Bool = true, trusting trusted: [TestSigners] = [.shared], team: String? = TestSigners.team, app: String? = nil, now: Date = Date()) -> DeviceSigner {
        DeviceSigner(isRequired: required, app: AppSignature(team: team, identifier: app, trusted: Set(trusted.map(\.certificate)), certificates: signers.issuers), vault: vault, now: { now })
    }

    private func kept(_ signers: TestSigners) -> KeptIdentity {
        KeptIdentity(certificate: signers.certificate, key: signers.key, issuers: [])
    }

    @Test func aGameWaitsForACertificateAndIsThenSignedOnce() throws {
        let work = try Workspace()
        let game = GameBundle(try work.framework())
        let code = game.url.appendingPathComponent("DmGame")
        let signer = signer()
        #expect(signer.blocker(of: game) == .signingCertificateNeeded)
        try signer.prepare(game)
        #expect(try Data(contentsOf: code) == TestCode.bytes())

        try signer.keep(kept(signers))
        #expect(signer.blocker(of: game) == nil)
        try signer.prepare(game)
        #expect(game.isSigned(by: signers.identity))
        #expect(game.certificates.count == 3)
        let signed = try Data(contentsOf: code)
        try signer.prepare(game)
        #expect(try Data(contentsOf: code) == signed)

        #expect(self.signer().blocker(of: game) == nil)
        #expect(vault.value != nil)
    }

    @Test func aGameIsSignedUnderTheAppsNameAndAgainWhenItHasAnother() throws {
        let work = try Workspace(), own = "org.example.potoo.TEAM123456"
        let game = GameBundle(try work.framework()), code = game.url.appendingPathComponent("DmGame")
        let earlier = signer(), signer = signer(app: own)
        try earlier.keep(kept(signers))
        try earlier.prepare(game)
        #expect(CodeSignature(of: code)?.identifier == "org.example.lantern")
        #expect(!game.isSigned(by: signers.identity, as: own))
        try signer.prepare(game)
        #expect(CodeSignature(of: code)?.identifier == own && game.isSigned(by: signers.identity, as: own))
        let signed = try Data(contentsOf: code)
        try signer.prepare(game)
        #expect(try Data(contentsOf: code) == signed)
    }

    @Test func aChangedInfoFileIsSignedAgain() throws {
        let work = try Workspace()
        let game = GameBundle(try work.framework())
        let signer = signer()
        try signer.keep(kept(signers))
        try signer.prepare(game)
        let info = game.url.appendingPathComponent("Info.plist")
        try (Data(contentsOf: info) + Data("\n".utf8)).write(to: info)
        #expect(!game.isSigned(by: signers.identity))
        try signer.prepare(game)
        #expect(game.isSigned(by: signers.identity))
    }

    @Test func aGameSignedElsewhereRunsUntilItsCertificateIsNoLongerTrusted() throws {
        let work = try Workspace()
        let game = GameBundle(try work.framework())
        try game.sign(by: signers.identity)
        #expect(signer().blocker(of: game) == nil)
        #expect(signer(now: Date(timeIntervalSinceNow: 400 * 86_400)).blocker(of: game) == .signingCertificateNeeded)
        #expect(signer(trusting: [Self.renewed]).blocker(of: game) == .signingCertificateNeeded)
        #expect(signer(team: "OTHER12345").blocker(of: game) == .signingCertificateNeeded)
    }

    @Test func aRenewedCertificateSignsTheGamesAgain() throws {
        let work = try Workspace()
        let game = GameBundle(try work.framework())
        let signer = signer(trusting: [.shared, Self.renewed])
        try signer.keep(kept(signers))
        try signer.prepare(game)
        try signer.keep(kept(Self.renewed))
        try signer.prepare(game)
        #expect(!game.isSigned(by: signers.identity))
        #expect(game.isSigned(by: Self.renewed.identity))
    }

    @Test func aCertificateTheAppWasNotInstalledWithIsRefusedAndTheOneBeforeStays() async throws {
        let signer = signer()
        try signer.keep(kept(signers))
        #expect(throws: Reason.signingCertificateForAnotherApp) { try signer.keep(kept(Self.renewed)) }
        let stranger = TestSigners(team: "OTHER12345")
        #expect { try signer.keep(kept(stranger)) } throws: { ($0 as? Reason)?.code == Reason.signingCertificateForAnotherApp.code }
        let old = TestSigners(expires: Date(timeIntervalSinceNow: -86_400))
        #expect(throws: Reason.signingCertificateExpired) { try self.signer(trusting: [old]).keep(kept(old)) }
        #expect(vault.value?.certificate == signers.certificate)
        let state = await signer.state()
        #expect(state.certificate?.team == TestSigners.team)
        #expect(state.problem == nil)
    }

    @Test func anExpiredCertificateSaysSoAndSignsNothing() async throws {
        let work = try Workspace()
        let game = GameBundle(try work.framework())
        try signer().keep(kept(signers))
        let later = signer(now: Date(timeIntervalSinceNow: 400 * 86_400))
        #expect(later.blocker(of: game) == .signingCertificateExpired)
        #expect(await later.state().problem == .signingCertificateExpired)
        try later.prepare(game)
        #expect(game.team == nil)
        try await later.removeCertificate()
        #expect(later.blocker(of: game) == .signingCertificateNeeded)
    }

    @Test func whereNoCertificateIsRequiredGamesAreSignedAdHoc() throws {
        let work = try Workspace()
        let game = GameBundle(try work.app())
        let signer = signer(required: false, team: nil)
        #expect(signer.blocker(of: game) == nil)
        #expect(!signer.takesCertificates)
        try signer.prepare(game)
        #expect(game.isSigned(by: nil))
        try FileManager.default.removeItem(at: game.url.appendingPathComponent("Contents/Info.plist"))
        try signer.prepare(game)
    }
}
