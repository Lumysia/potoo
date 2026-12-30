import BurrowCore
import BurrowFake
import Crypto
import Foundation
import PotooBurrow
import PotooFakes
import PotooInterface
import PotooTestSupport
import PotooTestWorld
import Testing
@testable import PotooAppModel

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct BellWaysTests {
    private let fake = FakeBurrow()

    private func app() async throws -> AppModel {
        AppModel(services: TestWorld.services(on: try await FakeScenario.preview(deviceClass: .iPhone).device, burrow: .ready(fake.burrow)))
    }

    private func pasted(from host: String = BellWays.webHost) -> String {
        func text(_ data: Data) -> String { data.base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "") }
        return "{\"url\":\"https://\(host)/abc\",\"key\":\"\(text(P256.KeyAgreement.PrivateKey().publicKey.x963Representation))\",\"secret\":\"\(text(Data(1...16)))\",\"signer\":\"\(text(P256.Signing.PrivateKey().rawRepresentation))\"}"
    }

    private var known: [Bell] { get async { await fake.burrow.network.settings().options.bells } }

    @Test func eachWayIsSetByItselfAndTheOneThatTellsMoreComesFirst() async throws {
        let app = try await app()
        let topic = BellWays.newAddress()
        await app.bells.use(topic)
        await app.bells.useWeb(pasted(), waiting: "Something new", call: "A call")
        let ways = await known
        guard ways.count == 2, case .webPush(let web) = ways[0], case .post(topic) = ways[1] else { Issue.record("\(ways)"); return }
        #expect(String(decoding: web.waiting, as: UTF8.self).contains("Something new"))

        await app.bells.stopWeb()
        #expect(await known == [.post(topic)])
        await app.bells.use(nil)
        #expect(await known.isEmpty)
        #expect(!app.bells.isWebOn && app.bells.address == nil)
    }

    @Test(arguments: ["hello", "somewhere.example"]) func anythingButPotooBellsOwnAddressIsRefused(_ source: String) async throws {
        let app = try await app()
        let topic = BellWays.newAddress()
        await app.bells.use(topic)
        #expect(app.bells.address == topic)
        await app.bells.useWeb(source.contains(".") ? pasted(from: source) : source, waiting: "Something new", call: "A call")
        #expect(app.bells.isPasteRefused)
        #expect(await known == [.post(topic)])
        #expect(["ntfy.sh/a", "http://ntfy.sh/a", "https://ntfy.sh/", "https://"].allSatisfy { BellWays.address($0) == nil })
        await app.bells.useWeb(pasted(), waiting: "Something new", call: "A call")
        #expect(!app.bells.isPasteRefused && app.bells.isWebOn)
    }
}
