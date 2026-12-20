import Foundation
import PotooFakes
import PotooInterface
import Testing

@Suite struct RelinkTests {
    @Test("a build laid out as copies is laid out again from the stored chunks at the next start")
    func copiesAreLinkedAgain() async throws {
        let rig = try await Rig.make()
        let build = try await rig.install()
        await rig.engine.layOutAsCopies(build)
        #expect(!(await rig.engine.sharesStore(build)))

        let reopened = try await rig.reopened()
        try await eventually { await rig.engine.sharesStore(build) }
        #expect(await reopened.state(of: rig.title).current?.request == build.request)
        await rig.finish()
    }

    @Test("a build that already shares the store is not laid out again")
    func linkedBuildIsLeftAlone() async throws {
        let rig = try await Rig.make()
        let build = try await rig.install()
        try await Task.sleep(for: .milliseconds(300))
        let before = await rig.engine.placements[build.request]

        _ = try await rig.reopened()
        try await Task.sleep(for: .milliseconds(300))
        #expect(await rig.engine.placements[build.request] == before)
        await rig.finish()
    }
}
