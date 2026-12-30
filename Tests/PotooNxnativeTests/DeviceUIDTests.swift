import EngineStandIns
import Foundation
import PotooInterface
import Testing
@testable import PotooKeeping
@testable import PotooNxnative

@Suite struct DeviceUIDTests {
    private static let device = "00ab00cd00ef0011"
    private static let second = UserSlot(rawValue: 2)!
    private static let first = "78626c0000000001"

    private func plan(slot: UserSlot = .primary, person: PersonRef? = nil, policy: UserIDPolicy = .perDevice, consoleUser: String? = nil) -> SessionPlan {
        let build = InstalledBuild(request: "r", artifact: ArtifactManifest(engine: .nxnative, engineCommit: "c", title: "0100000000010000", gameBuild: "b", buildKey: "k", chunks: []), files: [:], folder: URL(fileURLWithPath: "/"))
        return SessionPlan(build: build, userSlot: slot, saves: .localOnly, onlineIdentity: person, userIDPolicy: policy, consoleUser: consoleUser)
    }

    private func ids(_ plan: SessionPlan) -> [String]? {
        DeviceUID.users(of: plan, device: Self.device)?.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
    }

    @Test func aDeviceMakesItsIdOnce() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-uid-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let places = EngineFolders(root: root, caches: root.appendingPathComponent("caches", isDirectory: true))
        let made = DeviceUID.device(places)
        #expect(DeviceUID.valid(made))
        #expect(DeviceUID.device(places) == made)
    }

    @Test func aGameThatKeepsItsUsersPerDeviceNamesNone() {
        #expect(ids(plan()) == nil)
        #expect(ids(plan(policy: .followsPerson)) == nil)
        #expect(ids(plan(consoleUser: "not hex")) == nil)
    }

    @Test func aPersonHasOneIdInAnySlotAndOnlyTheirSlotIsNamed() throws {
        let mine = DeviceUID.derived(from: "person-1") + Self.first
        #expect(ids(plan(person: "person-1", policy: .followsPerson)) == [mine] + Array(repeating: "", count: 7))
        #expect(ids(plan(slot: Self.second, person: "person-1", policy: .followsPerson)) == ["", mine] + Array(repeating: "", count: 6))
    }

    @Test func anAdoptedIdentityIsTheOneSessionsUseAndABadOneIsRefused() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("potoo-uid-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let places = EngineFolders(root: root, caches: root.appendingPathComponent("caches", isDirectory: true))
        let runtime = NxnativeRuntime(saves: KeptSaves(places: places))
        await #expect(throws: Reason.malformed) { try await runtime.adoptDeviceIdentity("not hex") }
        try await runtime.adoptDeviceIdentity("00AB00CD00EF0011")
        #expect(DeviceUID.device(places) == "00ab00cd00ef0011")
    }

    @Test func aGameWhoseSaveNamesAConsoleUserSeesThatOneOnEveryDevice() {
        let named = "fdc3e3681726f0b3" + Self.first
        #expect(ids(plan(person: "person-1", policy: .followsPerson, consoleUser: "FDC3E3681726F0B3"))?.first == named)
        #expect(ids(plan(consoleUser: "fdc3e3681726f0b3"))?.first == named)
    }

    @Test func aPlayerWhoTakesTheFirstUsersIdLeavesItAnother() {
        #expect(ids(plan(slot: Self.second, consoleUser: Self.device)) == [Self.device + "78626c0000000002", Self.device + Self.first] + Array(repeating: "", count: 6))
    }
}
