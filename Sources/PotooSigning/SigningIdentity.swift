import CryptoExtras
import Foundation
import PotooInterface

public struct SigningIdentity: Sendable {
    public let certificate: Certificate
    let chain: [Certificate]
    private let key: _RSA.Signing.PrivateKey

    public init(certificate: Data, key: Data, issuers: [Certificate]) throws(Reason) {
        guard let certificate = Certificate(certificate), let key = try? _RSA.Signing.PrivateKey(derRepresentation: key) else { throw .signingCertificateUnreadable }
        self.certificate = certificate
        self.key = key
        chain = certificate.chain(among: issuers)
    }

    var keyBytes: Data { key.derRepresentation }

    func sign(_ message: Data) throws -> Data {
        try key.signature(for: message, padding: .insecurePKCS1v1_5).rawRepresentation
    }
}
