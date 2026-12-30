import BurrowCore
import BurrowFake
import Crypto
import Foundation
import PotooBell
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

    private func app(hasRelay: Bool = true) async throws -> (AppModel, FakeDevice) {
        let device = try await FakeScenario.preview(deviceClass: .iPhone).device
        let place = BellPlace(pocket: BellPocket(folder: FileManager.default.temporaryDirectory.appending(path: "bell-\(UUID().uuidString)")), secrets: MemoryBellSecrets())
        let relay = try BellRelay(url: URL(string: "https://relay.example.net/ring")!, key: P256.KeyAgreement.PrivateKey().publicKey.x963Representation, topic: "app.example", environment: .development)
        let app = AppModel(services: TestWorld.services(on: device, burrow: .ready(fake.burrow), bell: hasRelay ? place : nil, bellRelay: hasRelay ? relay : nil))
        await app.services.settings.register([BellWays.definition], from: "notifications", for: nil)
        return (app, device)
    }

    private func pasted(from host: String = BellWays.webHost) -> String {
        func text(_ data: Data) -> String { data.base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "") }
        return "{\"url\":\"https://\(host)/abc\",\"key\":\"\(text(P256.KeyAgreement.PrivateKey().publicKey.x963Representation))\",\"secret\":\"\(text(Data(1...16)))\",\"signer\":\"\(text(P256.Signing.PrivateKey().rawRepresentation))\"}"
    }

    private var known: [Bell] { get async { await fake.burrow.network.settings().options.bells } }

    @Test func friendsRingThroughTheRelayOnlyWhileThePlayerAllowsIt() async throws {
        let (app, device) = try await app()
        let running = Task { await app.run() }
        defer { running.cancel() }
        await device.notifier.register(Data([1]))
        try await eventually { await self.known.count == 1 }
        let first = try #require(await known.first)
        await device.notifier.register(Data([2]))
        try await eventually { await self.known.first != first }
        #expect(await known.count == 1)

        await app.bells.setRelay(false)
        try await eventually { await self.known.isEmpty }
        await app.bells.setRelay(true)
        try await eventually { await self.known.count == 1 }
        await device.notifier.register(Data([2]), permission: .denied)
        try await eventually { await self.known.isEmpty }
    }

    @Test func eachWayIsSetByItselfAndTheOneThatShowsTheMessageComesFirst() async throws {
        let (app, device) = try await app()
        let running = Task { await app.run() }
        defer { running.cancel() }
        let topic = BellWays.newAddress()
        await app.bells.use(topic)
        await app.bells.useWeb(pasted(), waiting: "Something new", call: "A call")
        await device.notifier.register(Data([1]))
        try await eventually { await self.known.count == 3 }
        let ways = await known
        guard case .relay = ways[0], case .webPush(let web) = ways[1], case .post(topic) = ways[2] else { Issue.record("\(ways)"); return }
        #expect(String(decoding: web.waiting, as: UTF8.self).contains("Something new"))

        await app.bells.stopWeb()
        await app.bells.use(nil)
        #expect(await known == [ways[0]])
        #expect(!app.bells.isWebOn && app.bells.address == nil)
    }

    @Test(arguments: ["hello", "somewhere.example"]) func anythingButPotooBellsOwnAddressIsRefused(_ source: String) async throws {
        let (app, _) = try await app(hasRelay: false)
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
