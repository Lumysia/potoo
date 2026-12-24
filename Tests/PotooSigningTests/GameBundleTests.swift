import Crypto
import CryptoExtras
import Foundation
import PotooInterface
import SwiftASN1
import Testing
@testable import PotooSigning

@Suite struct GameBundleTests {
    let signers = TestSigners.shared

    private func signature(of file: URL) throws -> CodeSignature {
        try #require(CodeSignature(of: file))
    }

    private func checkPages(of file: URL) throws {
        let directory = try #require(try signature(of: file)[.codeDirectory])
        let code = try Data(contentsOf: file)
        let hashes = Int(try #require(directory.bigEndian(at: 16)))
        let limit = Int(try #require(directory.bigEndian(at: 32)))
        let pages = Int(try #require(directory.bigEndian(at: 28)))
        #expect(pages == (limit + 4095) / 4096)
        for page in 0..<pages {
            let bytes = code[(page * 4096)..<min(page * 4096 + 4096, limit)]
            #expect(directory.part(hashes + page * 32, 32) == Data(SHA256.hash(data: bytes)))
        }
        let macho = try MachO(file)
        let linkedit = try #require(macho.linkedit)
        #expect(linkedit.fileOffset + linkedit.fileSize == macho.size)
        #expect(macho.signature?.offset == limit)
    }

    private func special(_ slot: Slot, of file: URL) throws -> Data? {
        let directory = try #require(try signature(of: file)[.codeDirectory])
        return directory.part(Int(try #require(directory.bigEndian(at: 16))) - Int(slot.rawValue) * 32, 32)
    }

    @Test func anUnsignedFrameworkIsSignedByTheIdentity() throws {
        let work = try Workspace()
        let framework = try work.framework()
        let code = framework.appendingPathComponent("DmGame")
        let bundle = GameBundle(framework)
        #expect(!bundle.isSigned(by: signers.identity))
        #expect(!bundle.isSigned(by: nil))
        #expect(bundle.team == nil)

        try bundle.sign(as: signers.identity)

        #expect(bundle.isSigned(by: signers.identity))
        #expect(!bundle.isSigned(by: nil))
        #expect(bundle.team == TestSigners.team)
        try checkPages(of: code)
        let signature = try signature(of: code)
        #expect(signature.identifier == "org.example.lantern")
        #expect(signature.certificates.count == 3)
        #expect(try special(.info, of: code) == Data(SHA256.hash(data: try Data(contentsOf: framework.appendingPathComponent("Info.plist")))))
        #expect(try special(.resources, of: code) == Data(SHA256.hash(data: try Data(contentsOf: framework.appendingPathComponent("_CodeSignature/CodeResources")))))
        #expect(signature[.entitlements] == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: framework.path).filter { $0.hasPrefix(".") }.isEmpty)
    }

    @Test func theMessageSignsTheCodeDirectory() throws {
        let work = try Workspace()
        let framework = try work.framework()
        try GameBundle(framework).sign(as: signers.identity)
        let signature = try signature(of: framework.appendingPathComponent("DmGame"))
        let directory = try #require(signature[.codeDirectory])
        let node = try DER.parse(Array(try #require(signature[.message]).dropFirst(8)))
        let signer = try #require(node.children.last?.children.first?.children.last?.children.first)
        let attributes = signer.children[3]
        var signed = DER.Serializer()
        signed.appendConstructedNode(identifier: .set) { for child in attributes.children { $0.serialize(child) } }
        let key = try _RSA.Signing.PrivateKey(derRepresentation: signers.key).publicKey
        let value = try #require(signer.children.last).octets
        #expect(key.isValidSignature(_RSA.Signing.RSASignature(rawRepresentation: value), for: Data(signed.serializedBytes), padding: .insecurePKCS1v1_5))
        #expect(attributes.children.contains { $0.children.last?.children.first?.octets == Data(SHA256.hash(data: directory)) })
    }

    @Test func anotherIdentityReplacesTheSignature() throws {
        let work = try Workspace()
        let framework = try work.framework()
        let bundle = GameBundle(framework)
        let code = framework.appendingPathComponent("DmGame")
        try bundle.sign(as: signers.identity)
        let size = try MachO(code).size
        let next = TestSigners(team: "OTHER12345").identity

        try bundle.sign(as: next)

        #expect(bundle.isSigned(by: next))
        #expect(!bundle.isSigned(by: signers.identity))
        #expect(bundle.team == "OTHER12345")
        #expect(try MachO(code).size == size)
        try checkPages(of: code)
    }

    @Test func theSealListsEveryFileButTheProgram() throws {
        let work = try Workspace()
        let framework = try work.framework()
        try GameBundle(framework).sign(as: signers.identity)
        let seal = try #require(try PropertyListSerialization.propertyList(from: try Data(contentsOf: framework.appendingPathComponent("_CodeSignature/CodeResources")), format: nil) as? [String: Any])
        let files = try #require(seal["files"] as? [String: Any])
        let sealed = try #require(seal["files2"] as? [String: [String: Any]])
        #expect(Set(files.keys) == ["Info.plist", "tables.bin", "fr.lproj/InfoPlist.strings"])
        #expect(Set(sealed.keys) == ["tables.bin", "fr.lproj/InfoPlist.strings"])
        #expect(sealed["tables.bin"]?["hash2"] as? Data == Data(SHA256.hash(data: Data("tables".utf8))))
        #expect(sealed["fr.lproj/InfoPlist.strings"]?["optional"] as? Bool == true)
    }

    @Test(arguments: [true, false]) func aMacGameIsSignedFromTheInsideOut(hasIdentity: Bool) throws {
        let work = try Workspace()
        let app = try work.app()
        let identity = hasIdentity ? signers.identity : nil
        let bundle = GameBundle(app)

        try bundle.sign(as: identity)

        #expect(bundle.isSigned(by: identity))
        #expect(bundle.team == (hasIdentity ? TestSigners.team : nil))
        let host = app.appendingPathComponent("Contents/MacOS/dmhost")
        try checkPages(of: host)
        try checkPages(of: app.appendingPathComponent("Contents/MacOS/nxnative"))
        let seal = try #require(try PropertyListSerialization.propertyList(from: try Data(contentsOf: app.appendingPathComponent("Contents/_CodeSignature/CodeResources")), format: nil) as? [String: Any])
        let sealed = try #require(seal["files2"] as? [String: [String: Any]])
        #expect(Set(sealed.keys) == ["MacOS/dmhost", "Resources/AppIcon.icns"])
        #expect(sealed["MacOS/dmhost"]?["cdhash"] as? Data == (try signature(of: host)).codeHash)
    }

    @Test func aFailedSigningLeavesTheCodeAsItWas() throws {
        let work = try Workspace()
        let framework = try work.framework()
        let cramped = TestCode.bytes(room: false)
        let code = try work.write(cramped, "DmGame.framework/DmGame")
        #expect(throws: Reason.damagedFile.with(["code": "DmGame", "part": "no-room"])) { try GameBundle(framework).sign(as: signers.identity) }
        #expect(try Data(contentsOf: code) == cramped)
    }

    @Test func aCertificateTellsWhoseItIs() throws {
        let certificate = signers.identity.certificate
        #expect(certificate.name == "Example Development: Robin (ABCDE12345)")
        #expect(certificate.team == TestSigners.team)
        #expect(abs(certificate.expires.timeIntervalSinceNow - 86400 * 300) < 600)
        #expect(signers.identity.chain.map(\.name) == ["Example Relations", "Example Root"])
    }
}
