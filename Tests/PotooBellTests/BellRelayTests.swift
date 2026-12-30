import Crypto
import Foundation
import PotooInterface
import Testing
@testable import PotooBell

struct BellRelayTests {
    private let secret = P256.KeyAgreement.PrivateKey()
    private let place = BellPlace(pocket: BellPocket(folder: FileManager.default.temporaryDirectory.appending(path: "bell-\(UUID().uuidString)")), secrets: MemoryBellSecrets())
    private let url = URL(string: "https://relay.example.net/ring")!
    private let token = Data([0x0a, 0xff])
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func relay(_ environment: BellRelay.Environment = .production) throws -> BellRelay {
        try BellRelay(url: url, key: secret.publicKey.x963Representation, topic: "app.example", environment: environment)
    }

    @Test func theRelayReadsWhichDeviceToRingAndNothingElse() throws {
        struct Content: Decodable, Equatable {
            let token: String
            let topic: String
            let environment: String
            let expires: Int
        }
        let handle = try relay().handle(for: token, now: now)
        var opening = try HPKE.Recipient(privateKey: secret, ciphersuite: .P256_SHA256_AES_GCM_256, info: Data("potoo-relay handle 1".utf8), encapsulatedKey: handle.prefix(65))
        let plain = try opening.open(handle.dropFirst(65))
        #expect(try JSONDecoder().decode(Content.self, from: plain) == Content(token: "0aff", topic: "app.example", environment: "production", expires: 1_800_000_000 + 45 * 24 * 3600))
        #expect(handle.count <= 1024)
    }

    @Test func theAddressStaysUntilSomethingItHoldsChangesOrItGetsOld() throws {
        let first = try place.bell(through: relay(), token: token, of: "ana", now: now)
        #expect(first.url == url)
        #expect(try place.bell(through: relay(), token: token, of: "ana", now: now + 14 * 24 * 3600) == first)
        #expect(try place.bell(through: relay(), token: token, of: "ben", now: now) != first)
        let renewed = try place.bell(through: relay(), token: token, of: "ana", now: now + 15 * 24 * 3600)
        #expect(renewed != first)
        let moved = try place.bell(through: relay(), token: Data([1]), of: "ana", now: now + 15 * 24 * 3600)
        #expect(moved != renewed)
        #expect(try place.bell(through: relay(.development), token: Data([1]), of: "ana", now: now + 15 * 24 * 3600) != moved)
        place.forget("ben")
        #expect(place.pocket.registration(of: "ben") == nil)
    }
}
