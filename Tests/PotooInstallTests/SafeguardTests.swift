import Foundation
import PotooFakes
import PotooInstall
import PotooInterface
import PotooTestSupport
import Testing

/// A game the player can launch never goes away on an ordinary path: not by a rollback to a
/// build that can't be made whole, not by a cleanup under a running session.
struct SafeguardTests {
    @Test("a failed first launch keeps the new build until the old one is whole again, and rolls back once it is")
    func rollbackWaitsForAWholeFallback() async throws {
        let rig = try await Rig.make()
        let (first, second) = try await rig.updateWithBrokenFallback()
        await rig.client.setOffline(true)

        await rig.installer.firstLaunchEnded(rig.title, request: second.request, playable: false)
        try await eventually { await rig.client.refusedFetches > 0 }
        #expect(await rig.state().current?.request == second.request)
        #expect(await rig.state().fallback?.request == first.request)
        #expect(await rig.installer.launchAvailability(of: rig.title) == .available)

        await rig.client.setOffline(false)
        try await eventually { await rig.state().current?.request == first.request }
        #expect(await rig.installer.launchAvailability(of: rig.title) == .available)
        try await eventually { await rig.state().preparation == .failed(.firstLaunchFailed) }
        await rig.finish()
    }

    @Test("a manual rollback to a fallback that can't be made whole leaves the current build alone")
    func manualRollbackRefusesABrokenFallback() async throws {
        let rig = try await Rig.make()
        let (first, second) = try await rig.updateWithBrokenFallback()
        await rig.client.setOffline(true)

        await #expect(throws: Reason.offline) { try await rig.installer.rollBack(rig.title) }
        #expect(await rig.state().current?.request == second.request)
        #expect(await rig.state().fallback?.request == first.request)
        #expect(await rig.installer.launchAvailability(of: rig.title) == .available)

        await rig.client.setOffline(false)
        try await rig.installer.rollBack(rig.title)
        #expect(await rig.state().current?.request == first.request)
        #expect(await rig.installer.launchAvailability(of: rig.title) == .available)
        await rig.finish()
    }

    @Test("deleting a game while it runs keeps its files until the session ends")
    func deleteUnderARunningSession() async throws {
        let rig = try await Rig.make()
        let build = try await rig.install()
        let session = try await rig.engine.start(SessionPlan(build: build, saves: .localOnly))

        try await rig.installer.delete(rig.title)
        #expect(await rig.state().current == nil)
        #expect(build.files.values.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        #expect(FileManager.default.fileExists(atPath: build.folder.path))

        await (session as? FakeEngineSession)?.end(.exited)
        _ = try await rig.reopened()
        #expect(rig.chunkFiles().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: build.folder.path))
        await rig.finish()
    }

    @Test("an update proven while the old build still runs keeps the old build's files until it ends")
    func updateUnderARunningSession() async throws {
        let rig = try await Rig.make()
        let first = try await rig.joined(try await rig.install())
        await rig.installer.firstLaunchEnded(rig.title, request: first.request, playable: true)
        let session = try await rig.engine.start(SessionPlan(build: first, saves: .localOnly))

        let second = try await rig.joined(try await rig.choose(Rig.choice(update: Rig.game.versions[1].update)))
        await rig.installer.firstLaunchEnded(rig.title, request: second.request, playable: true)
        #expect(await rig.state().fallback == nil)
        #expect(first.files.values.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        #expect(FileManager.default.fileExists(atPath: first.folder.path))

        await (session as? FakeEngineSession)?.end(.exited)
        _ = try await rig.reopened()
        let kept = Set(second.files.keys)
        #expect(first.files.filter { !kept.contains($0.key) }.values.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
        #expect(!FileManager.default.fileExists(atPath: first.folder.path))
        await rig.finish()
    }

    @Test("verify doesn't lay out again a build a session is running")
    func verifyLeavesARunningBuildAlone() async throws {
        let rig = try await Rig.make()
        let build = try await rig.joined(try await rig.install())
        let marker = build.folder.appending(path: "placed")
        let session = try await rig.engine.start(SessionPlan(build: build, saves: .localOnly))
        let placedAt = try FileManager.default.attributesOfItem(atPath: marker.path)[.creationDate] as? Date
        await #expect(throws: Reason.busy) { try await rig.installer.verify(rig.title) }
        #expect(try FileManager.default.attributesOfItem(atPath: marker.path)[.creationDate] as? Date == placedAt)
        await (session as? FakeEngineSession)?.end(.exited)
        try await rig.installer.verify(rig.title)
        await rig.finish()
    }
}

extension Rig {
    /// A proven build A, then an update B awaiting its first launch, with A's own chunks gone.
    func updateWithBrokenFallback() async throws -> (InstalledBuild, InstalledBuild) {
        let first = try await joined(try await install())
        await installer.firstLaunchEnded(title, request: first.request, playable: true)
        let second = try await joined(try await choose(Rig.choice(update: Rig.game.versions[1].update)))
        let shared = Set(second.files.keys)
        for (digest, url) in first.files where !shared.contains(digest) {
            try FileManager.default.removeItem(at: url)
        }
        return (first, second)
    }
}
