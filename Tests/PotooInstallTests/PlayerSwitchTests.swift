import BurrowCore
import BurrowFake
import Foundation
import PotooBurrow
import PotooFakes
import PotooInstall
import PotooInterface
import PotooTestSupport
import Testing

@MainActor
struct PlayerSwitchTests {
    private let intents = LatestRecords<String, InstallIntent>(InstallIntent.self)

    private func player(_ name: String) async throws -> AppData {
        let data = FakeBurrow(.fresh(name)).burrow.data
        try await data.register(DataKinds.all)
        return data
    }

    @Test("a game removed while another player was on stays removed when the first player comes back")
    func removedByAnotherPlayer() async throws {
        let rig = try await Rig.make()
        try await rig.install()
        let key = InstallIntent(device: rig.device.id, title: rig.title, wanted: true, at: Date()).recordKey
        let first = try await player("First")
        await rig.installer.connect(first)
        try await eventually { try await first.values(in: intents)[key]?.wanted == true }
        await rig.installer.disconnect()

        let second = try await player("Second")
        await rig.installer.connect(second)
        try await rig.installer.delete(rig.title)
        try await rig.library.remove(rig.title)
        try await eventually { try await second.values(in: intents)[key]?.wanted == false }
        await rig.installer.disconnect()

        await rig.installer.connect(first)
        try await eventually { try await first.values(in: intents)[key]?.wanted == false }
        let state = await rig.state()
        #expect(state.current == nil)
        #expect(state.preparation == nil)
        await rig.finish()
    }

    @Test("a wish for a game this device's library doesn't have starts nothing")
    func wishWithoutGame() async throws {
        let rig = try await Rig.make()
        let data = try await player("Player")
        await rig.installer.connect(data)
        var decisions = rig.installer.changes().makeAsyncIterator()
        let absent: TitleID = "0100f00d0000aaaa"
        let wish = InstallIntent(device: rig.device.id, title: absent, wanted: true, at: Date())
        try await data.set(wish, for: wish.recordKey, in: intents)
        let next: TitleID = "0100f00d0000ffff"
        let marker = InstallIntent(device: rig.device.id, title: next, wanted: false, at: Date())
        try await data.set(marker, for: marker.recordKey, in: intents)
        while let title = await decisions.next(), title != next {}
        #expect(await rig.installer.state(of: absent).preparation == nil)
        await rig.finish()
    }
}
