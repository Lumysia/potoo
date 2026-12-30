import BurrowCore
import Crypto
import Foundation
import PotooInterface

/// The relay that hands a friend's bell to Apple for this copy of the app.
public struct BellRelay: Hashable, Sendable, Codable {
    public enum Environment: String, Hashable, Sendable, Codable {
        case development, production
    }

    /// The relay takes at most 60 days, and this device's clock may run fast.
    static let life: TimeInterval = 45 * 24 * 3600
    static let renewal: TimeInterval = 15 * 24 * 3600
    private static let info = Data("potoo-relay handle 1".utf8)

    public let url: URL
    let key: Data
    let topic: String
    let environment: Environment

    public init(url: URL, key: Data, topic: String, environment: Environment) throws(Reason) {
        guard url.scheme == "https", url.host()?.isEmpty == false, !topic.isEmpty, (try? P256.KeyAgreement.PublicKey(x963Representation: key)) != nil else { throw .malformed }
        self.url = url
        self.key = key
        self.topic = topic
        self.environment = environment
    }

    /// The relay this copy is built with, or nil in a copy without one.
    public static let ofThisCopy: BellRelay? = {
        func value(_ name: String) -> String? {
            (Bundle.main.object(forInfoDictionaryKey: name) as? String).flatMap { $0.isEmpty ? nil : $0 }
        }
        guard let host = value("PotooBellRelay"), let url = URL(string: "https://\(host)/ring"), let key = value("PotooBellRelayKey").flatMap(Data.init(base64URL:)),
              let topic = Bundle.main.bundleIdentifier, let environment = value("PotooPushEnvironment").flatMap(Environment.init) else { return nil }
        return try? BellRelay(url: url, key: key, topic: topic, environment: environment)
    }()

    /// What friends hand to the relay. Only the relay can read which device it names, and two of
    /// them never look alike, so nobody can tell that two players share a device.
    func handle(for token: Data, now: Date) throws(Reason) -> Data {
        struct Content: Encodable {
            let token: String
            let topic: String
            let environment: Environment
            let expires: Int
        }
        let content = Content(token: token.map { String(format: "%02x", $0) }.joined(), topic: topic, environment: environment, expires: Int(now.timeIntervalSince1970 + Self.life))
        do {
            var sender = try HPKE.Sender(recipientKey: P256.KeyAgreement.PublicKey(x963Representation: key), ciphersuite: .P256_SHA256_AES_GCM_256, info: Self.info)
            let sealed = try sender.seal(JSONEncoder().encode(content))
            return sender.encapsulatedKey + sealed
        } catch {
            throw Reason(error)
        }
    }
}

struct BellRegistration: Hashable, Sendable, Codable {
    let relay: BellRelay
    let token: Data
    let handle: Data
    let sealed: Date

    func isGood(for relay: BellRelay, token: Data, now: Date) -> Bool {
        self.relay == relay && self.token == token && (0..<BellRelay.renewal).contains(now.timeIntervalSince(sealed))
    }
}

extension BellPlace {
    /// The way friends ring `player` on this device through `relay`. It stays the same until it is
    /// renewed, since friends have to learn each new one.
    public func bell(through relay: BellRelay, token: Data, of player: PlayerID, now: Date = Date()) throws(Reason) -> RelayBell {
        if let kept = pocket.registration(of: player), kept.isGood(for: relay, token: token, now: now) { return RelayBell(url: relay.url, handle: kept.handle) }
        let made = BellRegistration(relay: relay, token: token, handle: try relay.handle(for: token, now: now), sealed: now)
        try pocket.keep(made, of: player)
        return RelayBell(url: relay.url, handle: made.handle)
    }
}

extension Data {
    public init?(base64URL text: String) {
        let plain = text.replacing("-", with: "+").replacing("_", with: "/").replacing("=", with: "")
        self.init(base64Encoded: plain + String(repeating: "=", count: (4 - plain.count % 4) % 4))
    }
}
