import Crypto
import Foundation
import SwiftASN1

/// The CMS message in a code signature: who signed the code directory, with their certificates.
enum SignedMessage {
    private static let signedData: ASN1ObjectIdentifier = [1, 2, 840, 113549, 1, 7, 2]
    private static let data: ASN1ObjectIdentifier = [1, 2, 840, 113549, 1, 7, 1]
    private static let sha256: ASN1ObjectIdentifier = [2, 16, 840, 1, 101, 3, 4, 2, 1]
    private static let rsa: ASN1ObjectIdentifier = [1, 2, 840, 113549, 1, 1, 1]
    private static let contentType: ASN1ObjectIdentifier = [1, 2, 840, 113549, 1, 9, 3]
    private static let messageDigest: ASN1ObjectIdentifier = [1, 2, 840, 113549, 1, 9, 4]
    private static let signingTime: ASN1ObjectIdentifier = [1, 2, 840, 113549, 1, 9, 5]
    private static let codeHashList: ASN1ObjectIdentifier = [1, 2, 840, 113635, 100, 9, 1]
    private static let codeHash: ASN1ObjectIdentifier = [1, 2, 840, 113635, 100, 9, 2]
    private static let explicit = ASN1Identifier(tagWithNumber: 0, tagClass: .contextSpecific)

    /// Room for everything beside the certificates.
    static let overhead = 4096

    static func sign(_ directory: Data, by identity: SigningIdentity, at time: Date) throws -> Data {
        let attributes = try attributes(of: directory, at: time)
        var signed = DER.Serializer()
        signed.appendConstructedNode(identifier: .set) { $0.serializeRawBytes(attributes) }
        let signature = try identity.sign(Data(signed.serializedBytes))
        let certificates = ([identity.certificate] + identity.chain).map { Array($0.bytes) }.sorted { $0.lexicographicallyPrecedes($1) }

        var message = DER.Serializer()
        try message.appendConstructedNode(identifier: .sequence) { info in
            try info.serialize(signedData)
            try info.appendConstructedNode(identifier: explicit) { content in
                try content.appendConstructedNode(identifier: .sequence) { body in
                    try body.serialize(1)
                    try body.appendConstructedNode(identifier: .set) { try algorithm(sha256, in: &$0) }
                    try body.appendConstructedNode(identifier: .sequence) { try $0.serialize(data) }
                    body.appendConstructedNode(identifier: explicit) { set in
                        for certificate in certificates { set.serializeRawBytes(certificate) }
                    }
                    try body.appendConstructedNode(identifier: .set) { signers in
                        try signers.appendConstructedNode(identifier: .sequence) { signer in
                            try signer.serialize(1)
                            signer.appendConstructedNode(identifier: .sequence) {
                                $0.serializeRawBytes(identity.certificate.issuer)
                                $0.serializeRawBytes(identity.certificate.serial)
                            }
                            try algorithm(sha256, in: &signer)
                            signer.appendConstructedNode(identifier: explicit) { $0.serializeRawBytes(attributes) }
                            try algorithm(rsa, in: &signer)
                            try signer.serialize(ASN1OctetString(contentBytes: Array(signature)[...]))
                        }
                    }
                }
            }
        }
        return Data(message.serializedBytes)
    }

    private static func algorithm(_ identifier: ASN1ObjectIdentifier, in coder: inout DER.Serializer) throws {
        try coder.appendConstructedNode(identifier: .sequence) {
            try $0.serialize(identifier)
            try $0.serialize(ASN1Null())
        }
    }

    private static func attributes(of directory: Data, at time: Date) throws -> [UInt8] {
        let digest = Data(SHA256.hash(data: directory))
        let list = try PropertyListSerialization.data(fromPropertyList: ["cdhashes": [digest.prefix(20)]], format: .xml, options: 0)
        return try [
            attribute(contentType) { try $0.serialize(data) },
            attribute(signingTime) { try $0.serialize(utc(time)) },
            attribute(messageDigest) { try $0.serialize(ASN1OctetString(contentBytes: Array(digest)[...])) },
            attribute(codeHashList) { try $0.serialize(ASN1OctetString(contentBytes: Array(list)[...])) },
            attribute(codeHash) { value in
                try value.appendConstructedNode(identifier: .sequence) {
                    try $0.serialize(sha256)
                    try $0.serialize(ASN1OctetString(contentBytes: Array(digest)[...]))
                }
            },
        ].sorted { $0.lexicographicallyPrecedes($1) }.flatMap { $0 }
    }

    private static func attribute(_ kind: ASN1ObjectIdentifier, _ value: (inout DER.Serializer) throws -> Void) throws -> [UInt8] {
        var coder = DER.Serializer()
        try coder.appendConstructedNode(identifier: .sequence) {
            try $0.serialize(kind)
            try $0.appendConstructedNode(identifier: .set, value)
        }
        return coder.serializedBytes
    }

    private static func utc(_ time: Date) throws -> UTCTime {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: time)
        return try UTCTime(year: parts.year ?? 0, month: parts.month ?? 0, day: parts.day ?? 0, hours: parts.hour ?? 0, minutes: parts.minute ?? 0, seconds: parts.second ?? 0)
    }

    static func certificates(in message: Data) -> [Certificate] {
        (body(of: message)?.first { $0.identifier == explicit }?.children ?? []).compactMap { Certificate(Data($0.encodedBytes)) }
    }

    /// What a message that carries its content says, as a provisioning profile does.
    static func content(of message: Data) -> Data? {
        guard let fields = body(of: message), fields.count > 2 else { return nil }
        return fields[2].children.last?.children.first?.octets
    }

    private static func body(of message: Data) -> [ASN1Node]? {
        guard let node = try? BER.parse(Array(message)) else { return nil }
        return node.children.last?.children.first?.children
    }
}
