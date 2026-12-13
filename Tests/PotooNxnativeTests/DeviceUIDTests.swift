import Foundation
import PotooInterface
import Testing
@testable import PotooNxnative

@Suite struct DeviceUIDTests {
    @Test func eachDeviceKeepsOneIdAndAPersonsIdIsTheSameEverywhere() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-uid-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let places = NxnativePlaces(root: root, caches: root.appendingPathComponent("caches", isDirectory: true))
        let build = InstalledBuild(request: "r", artifact: ArtifactManifest(engine: .nxnative, engineCommit: "c", title: "0100000000010000", gameBuild: "b", buildKey: "k", chunks: []), files: [:], folder: root)
        let device = DeviceUID.of(SessionPlan(build: build, saves: .localOnly), places: places)
        #expect(DeviceUID.valid(device))
        #expect(DeviceUID.of(SessionPlan(build: build, saves: .localOnly), places: places) == device)
        let person = DeviceUID.of(SessionPlan(build: build, saves: .localOnly, onlineIdentity: "person-1", userIDPolicy: .followsPerson), places: places)
        #expect(person == DeviceUID.derived(from: "person-1"))
        #expect(person != device)
        #expect(DeviceUID.of(SessionPlan(build: build, saves: .localOnly, userIDPolicy: .followsPerson), places: places) == device)
    }

    @Test func anAdoptedIdentityIsTheOneSessionsUseAndABadOneIsRefused() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-uid-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let places = NxnativePlaces(root: root, caches: root.appendingPathComponent("caches", isDirectory: true))
        let runtime = NxnativeRuntime(places: places)
        await #expect(throws: Reason.malformed) { try await runtime.adoptDeviceIdentity("not hex") }
        try await runtime.adoptDeviceIdentity("00AB00CD00EF0011")
        #expect(DeviceUID.device(places) == "00ab00cd00ef0011")
    }
}
