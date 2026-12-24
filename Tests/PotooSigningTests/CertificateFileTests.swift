#if os(macOS)
import Foundation
import PotooInterface
import Testing
@testable import PotooSigning

@Suite struct CertificateFileTests {
    private func openssl(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }

    private func certificateFile(in work: Workspace, password: String) throws -> URL {
        let signers = TestSigners.shared
        let certificate = try work.write(signers.certificate, "certificate.der")
        let key = try work.write(signers.key, "key.der")
        let pem = work.root.appendingPathComponent("certificate.pem"), keyPEM = work.root.appendingPathComponent("key.pem")
        try openssl(["x509", "-inform", "DER", "-in", certificate.path, "-out", pem.path])
        try openssl(["rsa", "-inform", "DER", "-in", key.path, "-out", keyPEM.path])
        let file = work.root.appendingPathComponent("Signing/certificate.p12")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try openssl(["pkcs12", "-export", "-in", pem.path, "-inkey", keyPEM.path, "-passout", "pass:\(password)", "-out", file.path])
        return file
    }

    @Test func aCertificateFileOpensWithItsPassword() throws {
        let work = try Workspace()
        let data = try Data(contentsOf: try certificateFile(in: work, password: "right"))
        #expect(throws: Reason.signingPasswordWrong) { try KeptIdentity(pkcs12: data, password: "wrong") }
        #expect(throws: Reason.signingCertificateUnreadable) { try KeptIdentity(pkcs12: Data("not one".utf8), password: "right") }
        let kept = try KeptIdentity(pkcs12: data, password: "right")
        #expect(kept.certificate == TestSigners.shared.certificate)
        #expect(throws: Never.self) { try SigningIdentity(certificate: kept.certificate, key: kept.key, issuers: TestSigners.shared.issuers) }
    }

    @Test func aDeliveredCertificateIsDeletedEvenWhenItIsRefused() throws {
        let work = try Workspace()
        let file = try certificateFile(in: work, password: "right")
        let signer = DeviceSigner(isRequired: true, app: AppSignature(team: TestSigners.team), vault: KeychainVault(service: "unused"))
        #expect(throws: Reason.signingPasswordWrong) { try signer.takeDelivered(from: file.deletingLastPathComponent()) }
        #expect(!FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path))
        #expect(try !signer.takeDelivered(from: file.deletingLastPathComponent()))
    }
}
#endif
