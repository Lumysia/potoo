import Foundation
import PotooInterface
import Testing
@testable import PotooSaves

private let phone: DeviceRef = "phone"
private let mac: DeviceRef = "mac"

private func entry(_ id: String, _ digest: String, after parents: [String] = [], on device: DeviceRef = phone, origin: SaveOrigin = .played, source: String? = nil) -> SaveLineageEntry {
    SaveLineageEntry(id: id, title: "0100f00d00010000", part: .player(.primary), digest: Digest(digest), parents: parents, device: device, gameBuild: "build", at: Date(timeIntervalSince1970: 1_800_000_000), origin: origin, source: source)
}

private func ready(_ choice: SaveChoice, against: String?) -> SaveCheck {
    .ready(SaveDecision(choice: choice, against: against.map { Digest($0) }))
}

private func fork(_ history: [SaveLineageEntry], local: String?, cloud: String?, against: String? = nil) -> SaveCheck {
    .ask(.fork(heads: SaveLineage(history).heads, local: local.map { version($0) }, cloud: cloud.map { version($0) }, against: (against ?? cloud).map { Digest($0) }))
}

private func version(_ digest: String, on device: DeviceRef? = nil) -> SaveVersion {
    SaveVersion(digest: Digest(digest), modified: Date(timeIntervalSince1970: 0), device: device)
}

private func decide(local: String?, cloud: String?, _ entries: [SaveLineageEntry], leftOpen: Set<String> = [], expected: String? = nil, alwaysAsk: Bool = false) -> SaveCheck {
    SaveRule.check(local: local.map { version($0) }, cloud: cloud.map { version($0) }, lineage: SaveLineage(entries), leftOpen: leftOpen, expected: expected.map { Digest($0) }, alwaysAsk: alwaysAsk)
}

private func held(_ id: String, in history: [SaveLineageEntry]) -> SaveLineageEntry? {
    history.first { $0.id == id }
}

private let start = entry("s0", "s0")

@Suite struct SaveRuleTests {
    @Test func continuingFromAnotherDeviceTakesTheCloudWithoutAsking() {
        let history = [start, entry("a1", "a1", after: ["s0"], on: mac)]
        #expect(decide(local: "s0", cloud: "a1", history) == ready(.cloud, against: "a1"))
    }

    @Test func aLocalSaveAheadOfTheCloudIsKeptAndSent() {
        let history = [start, entry("a1", "a1", after: ["s0"])]
        #expect(decide(local: "a1", cloud: "s0", history) == ready(.local, against: "s0"))
    }

    @Test func iCloudsServerSidePickIsAskedOnEveryDevice() {
        let history = [start, entry("a1", "a1", after: ["s0"], on: phone), entry("b1", "b1", after: ["s0"], on: mac)]
        #expect(decide(local: "a1", cloud: "b1", history) == fork(history, local: "a1", cloud: "b1"))
        #expect(decide(local: "b1", cloud: "a1", history) == fork(history, local: "b1", cloud: "a1"))
    }

    @Test func aCopyAnotherLineWentOnFromIsNotOfferedWhileASaveIsMissing() {
        let history = [start, entry("a1", "a1", after: ["s0"], on: phone), entry("b1", "b1", after: ["s0"], on: mac)]
        #expect(decide(local: "s0", cloud: "b1", history) == fork(history, local: nil, cloud: "b1"))
        #expect(decide(local: "a1", cloud: "s0", history) == fork(history, local: "a1", cloud: nil, against: "s0"))
        #expect(decide(local: "a1", cloud: nil, history) == fork(history, local: "a1", cloud: nil))
        #expect(decide(local: "s0", cloud: "s0", history) == .ask(.cloudBehind(newest: held("b1", in: history), cloud: version("s0"))))
        #expect(decide(local: "q", cloud: "s0", history) == fork(history, local: "q", cloud: nil, against: "s0"))
    }

    @Test func anAnswerSettlesOnlyTheHeadsWhoseSavesAreHere() {
        let heads = [entry("a1", "a1"), entry("b1", "b1", on: mac), entry("c1", "c1", on: "tablet")]
        let all = SaveQuestion.fork(heads: heads, local: version("a1"), cloud: version("b1"), against: "b1")
        #expect(all.missing.map(\.id) == ["c1"])
        #expect(all.decision(.local) == SaveDecision(choice: .local, against: "b1", settles: ["a1", "b1"], leavesOpen: ["c1"]))
        #expect(all.decision(.offline) == SaveDecision(choice: .offline, against: "b1"))
        let one = SaveQuestion.fork(heads: heads, local: version("a1"), cloud: nil, against: "s0")
        #expect(one.decision(.local) == SaveDecision(choice: .local, against: "s0", leavesOpen: ["b1", "c1"]))
        let unknown = SaveQuestion.cloudUnknown(heads: [entry("a1", "a1", on: mac)], local: version("s0"), cloud: version("z"))
        #expect(unknown.decision(.cloud) == SaveDecision(choice: .cloud, against: "z", leavesOpen: ["a1"]))
    }

    @Test func aLineLeftOpenCountsAgainOnceItsSaveIsHere() {
        let history = [start, entry("a1", "a1", after: ["s0"], on: phone), entry("b1", "b1", after: ["s0"], on: mac)]
        #expect(decide(local: "a1", cloud: "s0", history, leftOpen: ["b1"]) == ready(.local, against: "s0"))
        #expect(decide(local: "a1", cloud: "b1", history, leftOpen: ["b1"]) == fork(history, local: "a1", cloud: "b1"))
        let further = history + [entry("b2", "b2", after: ["b1"], on: mac)]
        #expect(decide(local: "a1", cloud: "s0", further, leftOpen: ["b1"]) == fork(further, local: "a1", cloud: nil, against: "s0"))
    }

    @Test func aChoiceMadeOnOneDeviceSettlesTheOthers() {
        let history = [
            start, entry("a1", "a1", after: ["s0"], on: phone), entry("b1", "b1", after: ["s0"], on: mac),
            entry("c", "a1", after: ["a1", "b1"], on: phone, origin: .chosen, source: "a1"),
        ]
        #expect(decide(local: "b1", cloud: "a1", history) == ready(.cloud, against: "a1"))
        #expect(decide(local: "s0", cloud: "a1", history) == ready(.cloud, against: "a1"))
    }

    @Test func aRestoredOlderSaveIsKeptAndSent() {
        let history = [start, entry("x", "x", after: ["s0"]), entry("y", "y", after: ["x"]), entry("r", "x", after: ["y"], origin: .restored)]
        #expect(decide(local: "x", cloud: "y", history) == ready(.local, against: "y"))
        #expect(decide(local: "y", cloud: "x", history) == ready(.cloud, against: "x"))
    }

    @Test func aCloudSaveWhoseHistoryHasNotArrivedIsAsked() {
        #expect(decide(local: "s0", cloud: "z", [start]) == .ask(.cloudUnknown(heads: [start], local: version("s0"), cloud: version("z"))))
    }

    @Test func aLocalSaveTheHistoryDoesNotKnowIsAsked() {
        let history = [start, entry("a1", "a1", after: ["s0"], on: mac)]
        #expect(decide(local: "q", cloud: "a1", history) == fork(history, local: "q", cloud: "a1"))
    }

    @Test func aCloudBehindWhatAnotherDeviceRecordedIsAsked() {
        let history = [start, entry("a1", "a1", after: ["s0"], on: mac)]
        #expect(decide(local: "s0", cloud: "s0", history, expected: "a1") == .ask(.cloudBehind(newest: held("a1", in: history), cloud: version("s0"))))
        #expect(decide(local: "s0", cloud: "a1", history, expected: "a1") == ready(.cloud, against: "a1"))
    }

    @Test func aConvertedSaveOnTopOfWhatWasPlayedIsTakenWithoutAsking() {
        let history = [start, entry("a1", "a1", after: ["s0"], on: mac), entry("c", "c", after: ["a1"], on: mac, origin: .converted)]
        #expect(decide(local: "c", cloud: nil, history, expected: "a1") == ready(.local, against: nil))
        #expect(decide(local: "c", cloud: "a1", history, expected: "a1") == ready(.local, against: "a1"))
    }

    @Test func aRestoredSaveGoesOnFromWhatWasRecorded() {
        let history = [start, entry("x", "x", after: ["s0"]), entry("y", "y", after: ["x"]), entry("r", "x", after: ["y"], origin: .restored)]
        #expect(decide(local: "x", cloud: "y", history, expected: "y") == ready(.local, against: "y"))
    }

    @Test func aCopyBehindWhatWasRecordedIsStillAskedWhateverTheTip() {
        let history = [start, entry("a1", "a1", after: ["s0"], on: mac), entry("c", "c", after: ["a1"], on: mac, origin: .converted)]
        #expect(decide(local: "s0", cloud: nil, history, expected: "a1") == .ask(.cloudBehind(newest: held("a1", in: history), cloud: nil)))
    }

    @Test func aRecordedSaveTheHistoryDoesNotKnowIsAskedAsBefore() {
        let history = [start, entry("c", "c", after: ["s0"], origin: .converted)]
        #expect(decide(local: "c", cloud: nil, history, expected: "n") == .ask(.cloudBehind(newest: nil, cloud: nil)))
    }

    @Test func aMissingCloudSaveIsAskedOnlyWhenTheHistoryWentFurther() {
        #expect(decide(local: "s0", cloud: nil, [start]) == ready(.local, against: nil))
        let history = [start, entry("a1", "a1", after: ["s0"], on: mac)]
        #expect(decide(local: "s0", cloud: nil, history) == .ask(.cloudBehind(newest: held("a1", in: history), cloud: nil)))
    }

    @Test func aCopyBehindTheTipIsNeverTakenWithoutAsking() {
        let history = [start, entry("a1", "a1", after: ["s0"])]
        #expect(decide(local: nil, cloud: "s0", history) == .ask(.cloudBehind(newest: held("a1", in: history), cloud: version("s0"))))
        #expect(decide(local: "s0", cloud: "s0", history) == .ask(.cloudBehind(newest: held("a1", in: history), cloud: version("s0"))))
        #expect(decide(local: "s0", cloud: nil, history) == .ask(.cloudBehind(newest: held("a1", in: history), cloud: nil)))
        #expect(decide(local: nil, cloud: "a1", history) == ready(.cloud, against: "a1"))
    }

    @Test func alwaysAskTurnsEveryDifferenceIntoAQuestion() {
        let history = [start, entry("a1", "a1", after: ["s0"], on: mac)]
        #expect(decide(local: "s0", cloud: "a1", history, alwaysAsk: true) == fork(history, local: "s0", cloud: "a1"))
        #expect(decide(local: "a1", cloud: "a1", history, alwaysAsk: true) == ready(.local, against: "a1"))
    }
}
