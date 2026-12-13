import Foundation
import PotooInterface
import Testing
@testable import PotooSaves

private let phone: DeviceID = "phone"
private let mac: DeviceID = "mac"
private let ipad: DeviceID = "ipad"

private func entry(_ id: String, _ digest: String, after parents: [String] = [], on device: DeviceID = phone, origin: SaveOrigin = .played, clean: Bool = true) -> SaveLineageEntry {
    SaveLineageEntry(id: id, title: "0100f00d00010000", slot: .primary, digest: Digest(digest), parents: parents, device: device, gameBuild: "build", at: Date(timeIntervalSince1970: 1_800_000_000), origin: origin, clean: clean)
}

private func version(_ digest: String, on device: DeviceID? = nil) -> SaveVersion {
    SaveVersion(digest: Digest(digest), modified: Date(timeIntervalSince1970: 0), device: device)
}

private func decide(local: String?, cloud: String?, _ entries: [SaveLineageEntry], expected: String? = nil, on device: DeviceID = phone, alwaysAsk: Bool = false) -> SaveCheck {
    SaveDecision.check(local: local.map { version($0) }, cloud: cloud.map { version($0) }, lineage: SaveLineage(entries), expected: expected.map { Digest($0) }, device: device, alwaysAsk: alwaysAsk)
}

private let start = entry("s0", "s0")

@Suite struct SaveDecisionTests {
    @Test func continuingFromAnotherDeviceTakesTheCloudWithoutAsking() {
        let history = [start, entry("a1", "a1", after: ["s0"], on: mac)]
        #expect(decide(local: "s0", cloud: "a1", history) == .ready(.cloud, against: "a1"))
    }

    @Test func aLocalSaveAheadOfTheCloudIsKeptAndSent() {
        let history = [start, entry("a1", "a1", after: ["s0"])]
        #expect(decide(local: "a1", cloud: "s0", history) == .ready(.local, against: "s0"))
    }

    @Test func iCloudsServerSidePickIsAskedOnEveryDevice() {
        let history = [start, entry("a1", "a1", after: ["s0"], on: phone), entry("b1", "b1", after: ["s0"], on: mac)]
        #expect(decide(local: "a1", cloud: "b1", history, on: phone) == .ask(.conflict(local: version("a1"), cloud: version("b1"))))
        #expect(decide(local: "b1", cloud: "a1", history, on: mac) == .ask(.conflict(local: version("b1"), cloud: version("a1"))))
        #expect(decide(local: "s0", cloud: "b1", history, on: ipad) == .ask(.conflict(local: version("s0"), cloud: version("b1"))))
    }

    @Test func aChoiceMadeOnOneDeviceSettlesTheOthers() {
        let history = [
            start, entry("a1", "a1", after: ["s0"], on: phone), entry("b1", "b1", after: ["s0"], on: mac),
            entry("c", "a1", after: ["a1", "b1"], on: phone, origin: .chosen),
        ]
        #expect(decide(local: "b1", cloud: "a1", history, on: mac) == .ready(.cloud, against: "a1"))
        #expect(decide(local: "s0", cloud: "a1", history, on: ipad) == .ready(.cloud, against: "a1"))
    }

    @Test func aRestoredOlderSaveIsKeptAndSent() {
        let history = [start, entry("x", "x", after: ["s0"]), entry("y", "y", after: ["x"]), entry("r", "x", after: ["y"], origin: .restored)]
        #expect(decide(local: "x", cloud: "y", history) == .ready(.local, against: "y"))
        #expect(decide(local: "y", cloud: "x", history, on: mac) == .ready(.cloud, against: "x"))
    }

    @Test func aCloudSaveWhoseHistoryHasNotArrivedIsAsked() {
        #expect(decide(local: "s0", cloud: "z", [start]) == .ask(.cloudUnknown(local: version("s0"), cloud: version("z"))))
    }

    @Test func aLocalSaveTheHistoryDoesNotKnowIsAsked() {
        let history = [start, entry("a1", "a1", after: ["s0"], on: mac)]
        #expect(decide(local: "q", cloud: "a1", history) == .ask(.conflict(local: version("q"), cloud: version("a1"))))
    }

    @Test func aCloudBehindWhatAnotherDeviceRecordedIsAsked() {
        let history = [start, entry("a1", "a1", after: ["s0"], on: mac)]
        #expect(decide(local: "s0", cloud: "s0", history, expected: "a1") == .ask(.cloudBehind(expected: "a1", cloud: version("s0"))))
        #expect(decide(local: "s0", cloud: "a1", history, expected: "a1") == .ready(.cloud, against: "a1"))
    }

    @Test func aMissingCloudSaveIsAskedOnlyWhenAnotherDeviceWroteOne() {
        #expect(decide(local: "s0", cloud: nil, [start]) == .ready(.local, against: nil))
        let history = [start, entry("a1", "a1", after: ["s0"], on: mac)]
        #expect(decide(local: "s0", cloud: nil, history) == .ask(.cloudBehind(expected: "a1", cloud: nil)))
    }

    @Test func alwaysAskTurnsEveryDifferenceIntoAQuestion() {
        let history = [start, entry("a1", "a1", after: ["s0"], on: mac)]
        #expect(decide(local: "s0", cloud: "a1", history, alwaysAsk: true) == .ask(.conflict(local: version("s0"), cloud: version("a1"))))
        #expect(decide(local: "a1", cloud: "a1", history, alwaysAsk: true) == .ready(.local, against: "a1"))
    }
}
