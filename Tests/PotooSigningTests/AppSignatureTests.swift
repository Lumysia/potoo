import Foundation
import Testing
@testable import PotooSigning

@Suite struct AppSignatureTests {
    private func signature(_ entitlements: [String: Any]?) throws -> CodeSignature {
        var blobs = [(Slot.codeDirectory, Blob.codeDirectory.wrap(Data(count: 80)))]
        if let entitlements {
            let list = try PropertyListSerialization.data(fromPropertyList: entitlements, format: .xml, options: 0)
            blobs.append((.entitlements, Blob.entitlements.wrap(list)))
        }
        return try #require(CodeSignature(CodeSigner.signature(blobs)))
    }

    @Test func aCopySignedWithoutTheContainerHasNoICloud() throws {
        #expect(try !AppSignature.hasICloud(signature(nil)))
        #expect(try !AppSignature.hasICloud(signature(["get-task-allow": true])))
        #expect(try AppSignature.hasICloud(signature(["com.apple.developer.ubiquity-container-identifiers": ["iCloud.org.example.lantern"]])))
    }

    @Test func theAppIsNamedAsItsProfileNamesIt() throws {
        #expect(try AppSignature.identifier(signature(["application-identifier": "TEAM123456.org.example.lantern.TEAM123456"])) == "org.example.lantern.TEAM123456")
        #expect(try AppSignature.identifier(signature(["application-identifier": "TEAM123456.*"])) == nil)
        #expect(try AppSignature.identifier(signature(["application-identifier": "TEAM123456.org.example.*"])) == nil)
    }

    @Test func aCopyWhoseSignatureCannotBeReadKeepsAskingICloud() {
        #expect(AppSignature.hasICloud(nil))
    }
}
