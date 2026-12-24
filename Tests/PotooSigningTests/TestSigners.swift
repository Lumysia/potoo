import CryptoExtras
import Foundation
import SwiftASN1
@testable import PotooSigning

/// Certificates made on the spot, issued as Apple's are: a root, an intermediate and a developer's.
struct TestSigners {
    static let shared = TestSigners()
    static let team = "TEAM123456"

    let key: Data
    let certificate: Data
    let issuers: [Certificate]

    init(team: String = TestSigners.team, expires: Date = Date(timeIntervalSinceNow: 86400 * 300)) {
        let keys = (0..<3).map { _ in try! _RSA.Signing.PrivateKey(keySize: .bits2048) }
        let root = [Certificate.commonName: "Example Root"]
        let middle = [Certificate.commonName: "Example Relations", Certificate.organizationalUnit: "G3"]
        let leaf = [Certificate.commonName: "Example Development: Robin (ABCDE12345)", Certificate.organizationalUnit: team]
        key = keys[2].derRepresentation
        certificate = Self.certificate(serial: 3, issuer: middle, subject: leaf, key: keys[2], signer: keys[1], expires: expires)
        issuers = [
            Self.certificate(serial: 1, issuer: root, subject: root, key: keys[0], signer: keys[0], expires: expires),
            Self.certificate(serial: 2, issuer: root, subject: middle, key: keys[1], signer: keys[0], expires: expires),
        ].compactMap(Certificate.init)
    }

    var identity: SigningIdentity { try! SigningIdentity(certificate: certificate, key: key, issuers: issuers) }

    private static func certificate(serial: Int, issuer: [ASN1ObjectIdentifier: String], subject: [ASN1ObjectIdentifier: String], key: _RSA.Signing.PrivateKey, signer: _RSA.Signing.PrivateKey, expires: Date) -> Data {
        let algorithm = { (coder: inout DER.Serializer) throws in
            try coder.appendConstructedNode(identifier: .sequence) {
                try $0.serialize([1, 2, 840, 113549, 1, 1, 11] as ASN1ObjectIdentifier)
                try $0.serialize(ASN1Null())
            }
        }
        let name = { (names: [ASN1ObjectIdentifier: String], coder: inout DER.Serializer) throws in
            try coder.appendConstructedNode(identifier: .sequence) { list in
                for (kind, text) in names.sorted(by: { $0.key.description < $1.key.description }) {
                    try list.appendConstructedNode(identifier: .set) {
                        try $0.appendConstructedNode(identifier: .sequence) {
                            try $0.serialize(kind)
                            try $0.serialize(ASN1UTF8String(text))
                        }
                    }
                }
            }
        }
        var body = DER.Serializer()
        try! body.appendConstructedNode(identifier: .sequence) { fields in
            try fields.appendConstructedNode(identifier: ASN1Identifier(tagWithNumber: 0, tagClass: .contextSpecific)) { try $0.serialize(2) }
            try fields.serialize(serial)
            try algorithm(&fields)
            try name(issuer, &fields)
            try fields.appendConstructedNode(identifier: .sequence) {
                try $0.serialize(time(Date(timeIntervalSince1970: 1_700_000_000)))
                try $0.serialize(time(expires))
            }
            try name(subject, &fields)
            fields.serializeRawBytes(key.publicKey.derRepresentation)
        }
        var whole = DER.Serializer()
        try! whole.appendConstructedNode(identifier: .sequence) {
            $0.serializeRawBytes(body.serializedBytes)
            try algorithm(&$0)
            try $0.serialize(ASN1BitString(bytes: Array(try signer.signature(for: Data(body.serializedBytes), padding: .insecurePKCS1v1_5).rawRepresentation)[...]))
        }
        return Data(whole.serializedBytes)
    }

    private static func time(_ date: Date) throws -> UTCTime {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return try UTCTime(year: parts.year!, month: parts.month!, day: parts.day!, hours: parts.hour!, minutes: parts.minute!, seconds: parts.second!)
    }
}
