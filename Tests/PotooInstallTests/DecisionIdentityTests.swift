import BurrowCore
import BurrowFake
import Foundation
import PotooBurrow
import PotooFakes
import PotooInstall
import PotooInterface
import PotooLibrary
import PotooTestSupport
import Testing

struct DecisionIdentityTests {
    @Test("a withdrawal that resumes after the player prepared again never removes the newer install")
    @MainActor
    func lateWithdrawal() async throws {
        let rig = try await Rig.make()
        let first = try await rig.install()
        await rig.installer.firstLaunchEnded(rig.title, request: first.request, playable: true)
        let data = FakeBurrow(.fresh("Player")).burrow.data
        try await data.register(DataKinds.all)
        await rig.installer.connect(data)
        let intents = LatestRecords<String, InstallIntent>(InstallIntent.self)
        let key = InstallIntent(device: rig.device.id, title: rig.title, wanted: true, at: Date()).recordKey
        try await eventually { try await data.values(in: intents)[key]?.wanted == true }

        await rig.host.hold(true)
        try await rig.library.choose(Rig.choice(update: Rig.game.versions[1].update))
        try await rig.installer.prepare(rig.title, on: nil)
        try await eventually { await rig.world.messages(BuildAccepted.self, for: Rig.person).count == 2 }
        await rig.client.gate.trap(.cancel)
        try await data.set(InstallIntent(device: rig.device.id, title: rig.title, wanted: false, at: Date()), for: key, in: intents)
        try await eventually { await rig.client.gate.isHolding(.cancel) }

        try await rig.installer.prepare(rig.title, on: nil)
        try await eventually { try await data.values(in: intents)[key]?.wanted == true }
        try await rig.host.release()
        try await eventually { await rig.settled(after: first.request) }
        let newer = try #require(await rig.state().current)
        await rig.installer.firstLaunchEnded(rig.title, request: newer.request, playable: true)

        var decisions = rig.installer.changes().makeAsyncIterator()
        let next: TitleID = "0100f00d0000ffff"
        let marker = InstallIntent(device: rig.device.id, title: next, wanted: false, at: Date())
        try await data.set(marker, for: marker.recordKey, in: intents)
        await rig.client.gate.release(.cancel)
        while let title = await decisions.next(), title != next {}
        #expect(await rig.state().current?.request == newer.request)
        #expect(FileManager.default.fileExists(atPath: newer.folder.path))
        #expect(await rig.installer.launchAvailability(of: rig.title) == .available)
        await rig.finish()
    }

    @Test("cleanup while an update downloads keeps the chunks it already fetched")
    func cleanupDuringDownload() async throws {
        let rig = try await Rig.make()
        let first = try await rig.install()
        await rig.client.gate.trap(.fetch, after: 1)
        try await rig.library.choose(Rig.choice(update: Rig.game.versions[1].update))
        try await rig.installer.prepare(rig.title, on: nil)
        try await eventually { await rig.client.gate.isHolding(.fetch) }

        await rig.installer.firstLaunchEnded(rig.title, request: first.request, playable: true)
        await rig.client.gate.release(.fetch)
        try await eventually { await rig.settled(after: first.request) }
        let second = try #require(await rig.state().current)
        #expect(second.files.values.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        #expect(await rig.installer.launchAvailability(of: rig.title) == .available)
        await rig.finish()
    }

    @Test("a reclaim offer kept from earlier doesn't delete a fallback it never named")
    func staleReclaimOffer() async throws {
        let rig = try await Rig.make()
        let first = try await rig.install()
        await rig.installer.firstLaunchEnded(rig.title, request: first.request, playable: true)
        let second = try await rig.choose(Rig.choice(update: Rig.game.versions[1].update))
        let offer = try #require(await rig.installer.reclaimable().first { $0.kind == .fallback })

        await rig.installer.firstLaunchEnded(rig.title, request: second.request, playable: true)
        let third = try await rig.choose(Rig.choice(update: Rig.game.versions[1].update, dlc: [Rig.game.dlc[0].digest]))
        #expect(await rig.state().fallback?.request == second.request)

        await #expect(throws: Reason.self) { try await rig.installer.reclaim(offer) }
        #expect(await rig.state().fallback?.request == second.request)
        #expect(await rig.state().current?.request == third.request)
        await rig.installer.firstLaunchEnded(rig.title, request: third.request, playable: false)
        #expect(await rig.state().current?.request == second.request)
        await rig.finish()
    }

    @Test("after a restart the latest play choice wins over a request made for an older one")
    func restartFollowsTheLatestChoice() async throws {
        let rig = try await Rig.make()
        try await rig.install()
        await rig.host.hold(true)
        try await rig.library.choose(Rig.choice(update: Rig.game.versions[1].update))
        try await rig.installer.prepare(rig.title, on: nil)
        try await eventually { await rig.world.messages(BuildAccepted.self, for: Rig.person).count == 2 }
        await rig.installer.stop()

        let latest = Rig.choice(update: Rig.game.versions[1].update, dlc: [Rig.game.dlc[0].digest])
        try await rig.library.choose(latest)
        let reopened = try await rig.reopened()
        try await rig.host.release()
        try await eventually {
            guard let current = await reopened.state(of: rig.title).current else { return false }
            return await rig.world.messages(BuildRequest.self, for: rig.host.id).first { $0.content.id == current.request }?.content.manifest.dlc.count == 1
        }
        #expect(await rig.library.choice(for: rig.title) == latest)
        await rig.finish()
    }

    @Test("a preparation stopped by a passing reason resumes its own request at the next start")
    func passingFailureResumes() async throws {
        let rig = try await Rig.make(availableBytes: FreeSpace.reserve)
        try await rig.installer.prepare(rig.title, on: nil)
        try await eventually { if case .failed(let reason) = await rig.state().preparation { reason.code == Reason.notEnoughSpace.code } else { false } }
        let requests = await rig.world.messages(BuildRequest.self, for: rig.host.id).map(\.content.id)
        await rig.installer.stop()

        rig.storage.setAvailableBytes(100_000_000_000)
        let reopened = try await rig.reopened()
        try await eventually { await reopened.state(of: rig.title).current != nil }
        #expect(await reopened.state(of: rig.title).current?.request == requests.last)
        #expect(await rig.world.messages(BuildRequest.self, for: rig.host.id).map(\.content.id) == requests)
        await rig.finish()
    }

    @Test("a preparation stopped by a lasting reason waits for the player at the next start")
    func lastingFailureStays() async throws {
        let rig = try await Rig.make()
        await rig.host.fail(at: "shaders", .buildFailed)
        try await rig.installer.prepare(rig.title, on: nil)
        try await eventually { if case .failed = await rig.state().preparation { true } else { false } }
        await rig.installer.stop()

        let reopened = try await rig.reopened()
        guard case .failed(let reason) = await reopened.state(of: rig.title).preparation else {
            Issue.record("the failure was dropped")
            return
        }
        #expect(!reason.passes)
        #expect(await rig.world.messages(BuildRequest.self, for: rig.host.id).count == 1)
        await rig.finish()
    }
}
