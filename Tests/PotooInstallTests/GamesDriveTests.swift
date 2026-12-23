import Foundation
import PotooFakes
import PotooInterface
import PotooTestSupport
import Testing
@testable import PotooInstall

@Suite(.timeLimit(.minutes(1)))
struct GamesDriveTests {
    @Test("nothing is created on a drive that isn't connected, and the folders appear once it is")
    func nothingOnAMissingDrive() throws {
        let volumes = FileManager.default.temporaryDirectory.appending(path: "potoo-volumes-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: volumes) }
        try FileManager.default.createDirectory(at: volumes, withIntermediateDirectories: true)
        let folder = InstallFolder(root: volumes.appending(path: "Drive/Potoo Games"), volumes: volumes)
        #expect(folder.unavailable?.code == Reason.gamesLocationDisconnected.code)
        #expect(folder.unavailable?.details["volume"] == "Drive")
        #expect(throws: Reason.gamesLocationDisconnected.with(["volume": "Drive"])) { try folder.startDownload("fake:a") }
        #expect(throws: Reason.gamesLocationDisconnected.with(["volume": "Drive"])) { try folder.writeCableWants(CableWantList(wants: [])) }
        folder.collect(keeping: InstallFolder.Protected())
        #expect(try FileManager.default.contentsOfDirectory(atPath: volumes.path).isEmpty)

        try FileManager.default.createDirectory(at: volumes.appending(path: "Drive"), withIntermediateDirectories: true)
        try folder.available()
        #expect(FileManager.default.fileExists(atPath: folder.chunks.path))
    }

    @Test("games on a drive that isn't connected say so, keep their records and files, and come back with the drive")
    func gamesWaitForTheirDrive() async throws {
        let rig = try await Rig.make()
        let build = try await rig.install()
        await rig.installer.stop()
        let installs = rig.storage.folder(.installs)
        let away = rig.storage.root.appending(path: "ejected")
        try FileManager.default.moveItem(at: installs, to: away)
        let requests = await rig.world.messages(BuildRequest.self, for: rig.host.id).count

        let reopened = try await rig.reopened(volumes: rig.storage.root)
        let state = await reopened.state(of: rig.title)
        #expect(state.current?.request == build.request)
        #expect(state.blocked?.code == Reason.gamesLocationDisconnected.code)
        #expect(!FileManager.default.fileExists(atPath: installs.path))
        #expect(await rig.world.messages(BuildRequest.self, for: rig.host.id).count == requests)

        try FileManager.default.moveItem(at: away, to: installs)
        await reopened.drivesChanged()
        try await eventually { await reopened.state(of: rig.title).blocked == nil }
        #expect(build.files.values.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        await rig.finish()
    }
}
