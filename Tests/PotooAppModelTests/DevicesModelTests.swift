import Foundation
import PotooAppModel
import PotooTestWorld
import Testing

@Suite(.timeLimit(.minutes(1)))
struct DevicesModelTests {
    @Test func aScannedCodeAddsADeviceAfterTheWordsMatch() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .mac))
        let model = app.devices(on: try #require(app.identity.burrow))
        let before = model.devices.count
        let payload = LinkPayload.text(qr: Data([1, 2, 3, 4]), shortCode: "K7Q2-9F3M")
        let adding = Task { await model.add(scanned: payload) }
        try await waitUntil {
            if case .compare = model.adding { true } else { false }
        }
        await model.confirmWords(match: true)
        await adding.value
        #expect(model.failure == nil)
        if case .added = model.adding {} else { Issue.record("Expected the device to be added, got \(String(describing: model.adding))") }
        try await waitUntil { model.devices.count == before + 1 }
    }

    @Test func somethingElseScannedIsRefused() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .mac))
        let model = app.devices(on: try #require(app.identity.burrow))
        await model.add(scanned: "https://example.com")
        #expect(model.failure == .invalid)
        #expect(LinkPayload.code(from: LinkPayload.text(qr: Data([9]), shortCode: "AB")) != nil)
    }
}
