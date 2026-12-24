import Crypto
import Foundation
import SwiftASN1

/// What a signature needs to know of an X.509 certificate.
public struct Certificate: Hashable, Sendable {
    static let commonName: ASN1ObjectIdentifier = [2, 5, 4, 3]
    static let organizationalUnit: ASN1ObjectIdentifier = [2, 5, 4, 11]

    public let bytes: Data
    /// The name of who it was issued to, as the keychain shows it.
    public let name: String
    /// The Apple developer team it belongs to.
    public let team: String?
    public let expires: Date
    let serial: Data
    let issuer: Data
    let subject: Data

    public init?(_ bytes: Data) {
        guard let node = try? DER.parse(Array(bytes)), let body = node.children.first?.children, let certificate = Self.read(body) else { return nil }
        self.bytes = bytes
        (serial, issuer, subject, expires) = certificate.fields
        name = certificate.names[Self.commonName] ?? ""
        team = certificate.names[Self.organizationalUnit]
    }

    private static func read(_ body: [ASN1Node]) -> (fields: (Data, Data, Data, Date), names: [ASN1ObjectIdentifier: String])? {
        let fields = body.first?.identifier == ASN1Identifier(tagWithNumber: 0, tagClass: .contextSpecific) ? Array(body.dropFirst()) : body
        guard fields.count >= 5, let end = fields[3].children.last.flatMap(date) else { return nil }
        var names: [ASN1ObjectIdentifier: String] = [:]
        for attribute in fields[4].children.flatMap(\.children) {
            let parts = attribute.children
            guard parts.count == 2, let kind = try? ASN1ObjectIdentifier(derEncoded: parts[0]), let text = parts[1].primitive else { continue }
            names[kind] = String(decoding: text, as: UTF8.self)
        }
        return ((Data(fields[0].encodedBytes), Data(fields[2].encodedBytes), Data(fields[4].encodedBytes), end), names)
    }

    private static func date(_ node: ASN1Node) -> Date? {
        if let time = try? UTCTime(derEncoded: node) { return date(time.year, time.month, time.day, time.hours, time.minutes, time.seconds) }
        guard let time = try? GeneralizedTime(derEncoded: node) else { return nil }
        return date(time.year, time.month, time.day, time.hours, time.minutes, time.seconds)
    }

    private static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, _ second: Int) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))
    }

    /// This certificate's issuers among `others`, the nearest first.
    func chain(among others: [Certificate]) -> [Certificate] {
        var chain: [Certificate] = []
        var last = self
        while last.issuer != last.subject, let next = others.first(where: { $0.subject == last.issuer && !chain.contains($0) }) {
            chain.append(next)
            last = next
        }
        return chain
    }
}

extension ASN1Node {
    var children: [ASN1Node] {
        if case .constructed(let nodes) = content { Array(nodes) } else { [] }
    }

    var primitive: ArraySlice<UInt8>? {
        if case .primitive(let bytes) = content { bytes } else { nil }
    }

    /// The bytes of an octet string, also one written in pieces.
    var octets: Data {
        primitive.map { Data($0) } ?? children.reduce(into: Data()) { $0.append($1.octets) }
    }
}
