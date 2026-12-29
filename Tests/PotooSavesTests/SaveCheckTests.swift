import Foundation
import PotooInterface
import Testing

private let phone: DeviceRef = "phone"
private let mac: DeviceRef = "mac"

private func entry(_ id: String, _ digest: String, after parents: [String] = [], on device: DeviceRef = phone, origin: SaveOrigin = .played, source: String? = nil, at: Double = 0) -> SaveLineageEntry {
    SaveLineageEntry(id: id, title: "0100f00d00010000", part: .player(.primary), digest: Digest(digest), parents: parents, device: device, gameBuild: "build", at: Date(timeIntervalSince1970: 1_800_000_000 + at), origin: origin, source: source)
}

private func version(_ digest: String) -> SaveVersion {
    SaveVersion(digest: Digest(digest), modified: Date(timeIntervalSince1970: 0), device: nil)
}

private struct Asked: Equatable, CustomStringConvertible {
    var kind: String
    var offers: [String]
    var missing: [String]

    var description: String { "\(kind) offers=\(offers) missing=\(missing)" }
}

private enum Check: Equatable {
    case ready(SaveChoice)
    case asked(Asked)

    init(_ check: SaveCheck) {
        switch check {
        case .ready(let decision): self = .ready(decision.choice)
        case .ask(let question):
            let kind = switch question {
            case .fork: "fork"
            case .cloudBehind: "behind"
            case .cloudUnknown: "unknown"
            case .cloudDamaged: "damaged"
            case .cloudUnavailable: "unavailable"
            }
            self = .asked(Asked(kind: kind, offers: question.offers.map { "\($0.isOlder ? "older " : "")\($0.choice.rawValue)" }, missing: question.missing.map(\.id)))
        }
    }
}

/// What this device last had in common with the cloud: the copy that is there now, unless a test says otherwise.
private enum Agreed {
    case withTheCloud
    case on(String?)
}

private func compare(local: String?, cloud: String?, _ entries: [SaveLineageEntry], leftOpen: Set<String> = [], expected: String? = nil, alwaysAsk: Bool = false, agreed: Agreed = .withTheCloud, isWhole: Bool = true) -> SaveCheck {
    let agreed = switch agreed {
    case .withTheCloud: cloud
    case .on(let digest): digest
    }
    return .comparing(SaveReport(local: local.map(version), cloud: cloud.map(version), agreed: agreed.map { Digest($0) }), in: SaveLineage(entries, damaged: isWhole ? [] : [mac]), leftOpen: leftOpen, expected: expected.map { Digest($0) }, alwaysAsk: alwaysAsk)
}

private func decide(local: String?, cloud: String?, _ entries: [SaveLineageEntry], leftOpen: Set<String> = [], expected: String? = nil, alwaysAsk: Bool = false, agreed: Agreed = .withTheCloud, isWhole: Bool = true) -> Check {
    Check(compare(local: local, cloud: cloud, entries, leftOpen: leftOpen, expected: expected, alwaysAsk: alwaysAsk, agreed: agreed, isWhole: isWhole))
}

private func decision(_ choice: SaveChoice, _ check: SaveCheck) -> SaveDecision? {
    guard case .ask(let question) = check else { return nil }
    return question.offers.first { $0.choice == choice }?.decision
}

private func fork(_ offers: String..., missing: [String] = []) -> Check { .asked(Asked(kind: "fork", offers: offers, missing: missing)) }
private func behind(_ offers: String..., missing: String? = nil) -> Check { .asked(Asked(kind: "behind", offers: offers, missing: missing.map { [$0] } ?? [])) }

private func unknown(_ offers: String...) -> Check { .asked(Asked(kind: "unknown", offers: offers, missing: [])) }

private let start = entry("s0", "s0")
private let apart = [start, entry("a1", "a1", after: ["s0"], on: phone), entry("b1", "b1", after: ["s0"], on: mac)]

@Suite struct SaveCheckTests {
    @Test func continuingFromAnotherDeviceTakesTheCloudWithoutAsking() {
        #expect(decide(local: "s0", cloud: "a1", [start, entry("a1", "a1", after: ["s0"], on: mac)]) == .ready(.cloud))
    }

    @Test func aLocalSaveAheadOfTheCloudIsKeptAndSent() {
        let history = [start, entry("a1", "a1", after: ["s0"])]
        #expect(compare(local: "a1", cloud: "s0", history) == .ready(SaveDecision(choice: .local, here: "a1", against: "s0")))
    }

    @Test func iCloudsServerSidePickIsAskedOnEveryDevice() {
        #expect(decide(local: "a1", cloud: "b1", apart) == fork("cloud", "local"))
        #expect(decide(local: "b1", cloud: "a1", apart) == fork("cloud", "local"))
    }

    @Test func everyCopyHereIsOfferedWhileASaveIsMissing() {
        #expect(decide(local: "s0", cloud: "b1", apart) == fork("cloud", "older local", missing: ["a1"]))
        #expect(decide(local: "a1", cloud: "s0", apart) == fork("older cloud", "local", missing: ["b1"]))
        #expect(decide(local: "a1", cloud: nil, apart) == fork("local", missing: ["b1"]))
        #expect(decide(local: "s0", cloud: "s0", apart) == behind("older local", missing: "b1"))
        #expect(decide(local: nil, cloud: "s0", apart) == behind("older cloud", missing: "b1"))
        #expect(decide(local: nil, cloud: nil, apart) == behind(missing: "b1"))
    }

    @Test func anOlderCopyIsPlacedInTheHistoryByWhatItWasMadeFromNotByItsClock() {
        let restored = [start, entry("a1", "a", after: ["s0"], at: 100), entry("b1", "b", after: ["a1"], at: 2), entry("a2", "a", after: ["b1"], origin: .restored, source: "a1", at: 3), entry("m1", "m", after: ["a2"], on: mac)]
        #expect(decision(.cloud, compare(local: "s0", cloud: "a", restored))?.settles == ["a2"])
    }

    @Test func bothCopiesAreOfferedWhenBothAreOlderThanTheMissingOnes() {
        let entries = [
            entry("a1", "a", at: 1), entry("b1", "b", after: ["a1"], at: 2), entry("m1", "m", after: ["b1"], at: 3),
            entry("b2", "b", on: mac, at: 1), entry("a2", "a", after: ["b2"], on: mac, at: 2), entry("n1", "n", after: ["a2"], on: mac, at: 3),
        ]
        #expect(decide(local: "a", cloud: "b", entries) == behind("older cloud", "older local", missing: "n1"))
        #expect(decide(local: "a", cloud: "b", entries.reversed()) == behind("older cloud", "older local", missing: "n1"))
    }

    @Test func aNewGameNeverHidesTheOlderSaveInTheCloud() {
        for missing in [apart, [start, entry("a1", "a1", after: ["s0"], on: phone)]] {
            let history = missing + [entry("n", "n", on: "tablet")], open = missing.dropFirst().map(\.id)
            #expect(decide(local: "n", cloud: "s0", history) == fork("older cloud", "local", missing: open))
            #expect(decision(.cloud, compare(local: "n", cloud: "s0", history)) == SaveDecision(choice: .cloud, here: "n", against: "s0", settles: ["n"], leavesOpen: open))
        }
        #expect(decide(local: "q", cloud: "s0", apart) == fork("older cloud", "local", missing: ["a1", "b1"]))
    }

    @Test func anAnswerSettlesOnlyTheHeadsWhoseSavesAreHere() {
        let history = apart + [entry("c1", "c1", after: ["s0"], on: "tablet")]
        let all = compare(local: "a1", cloud: "b1", history)
        #expect(decision(.local, all) == SaveDecision(choice: .local, here: "a1", against: "b1", settles: ["a1", "b1"], leavesOpen: ["c1"]))
        #expect(decision(.local, compare(local: "a1", cloud: "s0", history)) == SaveDecision(choice: .local, here: "a1", against: "s0", leavesOpen: ["b1", "c1"]))
        guard case .ask(let question) = all else {
            Issue.record("three lines of play must be asked about")
            return
        }
        #expect(question.decision(.offline) == SaveDecision(choice: .offline))
        #expect(question.decision(.local).leavesOpen == ["c1"])
    }

    @Test func goingOnFromAnOlderSaveFollowsItAndLeavesTheMissingOnesOpen() {
        #expect(decision(.local, compare(local: "s0", cloud: "s0", apart)) == SaveDecision(choice: .local, here: "s0", against: "s0", settles: ["s0"], leavesOpen: ["a1", "b1"]))
        #expect(decision(.cloud, compare(local: nil, cloud: "s0", [start, entry("a1", "a1", after: ["s0"])])) == SaveDecision(choice: .cloud, against: "s0", settles: ["s0"], leavesOpen: ["a1"]))
    }

    @Test func aSaveTurnedDownBeforeItsHistoryArrivedIsKnownToBeTurnedDown() {
        let history = [start, entry("a1", "a1", after: ["s0"])]
        let check = compare(local: "a1", cloud: "z", history)
        #expect(Check(check) == .asked(Asked(kind: "unknown", offers: ["cloud", "local"], missing: [])))
        #expect(decision(.local, check) == SaveDecision(choice: .local, here: "a1", against: "z", settles: ["a1"]))
        #expect(decision(.cloud, check) == SaveDecision(choice: .cloud, here: "a1", against: "z", settles: ["a1"]))
        #expect(decision(.cloud, compare(local: "s0", cloud: "z", history)) == SaveDecision(choice: .cloud, here: "s0", against: "z", leavesOpen: ["a1"]))
    }

    @Test func aLineLeftOpenCountsAgainOnceItsSaveIsHere() {
        #expect(decide(local: "a1", cloud: "s0", apart, leftOpen: ["b1"]) == .ready(.local))
        #expect(decide(local: "a1", cloud: "b1", apart, leftOpen: ["b1"]) == fork("cloud", "local"))
        let further = apart + [entry("b2", "b2", after: ["b1"], on: mac)]
        #expect(decide(local: "a1", cloud: "s0", further, leftOpen: ["b1"]) == fork("older cloud", "local", missing: ["b2"]))
    }

    @Test func aSaveLeftOpenIsNotAskedAboutAgainForHavingBeenPlayedLast() {
        #expect(decide(local: "a1", cloud: "a1", apart, leftOpen: ["b1"], expected: "b1") == .ready(.local))
        #expect(decide(local: "a1", cloud: "a1", apart, leftOpen: ["b1"], expected: "b2") == behind("local"))
    }

    @Test func aRecordedSaveThatNeverArrivesIsAskedAboutOnce() {
        let check = compare(local: "s0", cloud: "s0", [start], expected: "gone")
        #expect(decision(.local, check)?.leavesOpen == ["gone"])
        #expect(decide(local: "s0", cloud: "s0", [start], leftOpen: ["gone"], expected: "gone") == .ready(.local))
        #expect(decide(local: "s0", cloud: "s0", [start, entry("g", "gone", after: ["s0"], on: mac)], leftOpen: ["gone"], expected: "gone") == behind("older local", missing: "g"))
    }

    @Test func aChoiceMadeOnOneDeviceSettlesTheOthers() {
        let history = apart + [entry("c", "a1", after: ["a1", "b1"], on: phone, origin: .chosen, source: "a1")]
        #expect(decide(local: "b1", cloud: "a1", history) == .ready(.cloud))
        #expect(decide(local: "s0", cloud: "a1", history) == .ready(.cloud))
    }

    @Test func aRestoredOlderSaveIsKeptAndSent() {
        let history = [start, entry("x", "x", after: ["s0"]), entry("y", "y", after: ["x"]), entry("r", "x", after: ["y"], origin: .restored)]
        for expected in [nil, "y"] {
            #expect(decide(local: "x", cloud: "y", history, expected: expected) == .ready(.local))
            #expect(decide(local: "y", cloud: "x", history, expected: expected) == .ready(.cloud))
        }
    }

    @Test(arguments: ["y", nil]) func aCloudThatWentBackToAnOlderSaveIsAsked(agreed: String?) {
        let history = [entry("x", "x"), entry("y", "y", after: ["x"])]
        #expect(decide(local: "y", cloud: "x", history, agreed: .on(agreed)) == unknown("older cloud", "local"))
        #expect(decide(local: "y", cloud: "x", history, agreed: .on("x")) == .ready(.local))
        #expect(decide(local: "x", cloud: "y", history, agreed: .on(agreed)) == .ready(.cloud))
    }

    @Test func aHistoryThatIsNotWholeNeverPicksBetweenTwoSaves() {
        let history = [entry("x", "x"), entry("y", "y", after: ["x"])]
        #expect(decide(local: "y", cloud: "x", history, isWhole: false) == unknown("older cloud", "local"))
        #expect(decide(local: "x", cloud: "y", history, isWhole: false) == unknown("cloud", "older local"))
        #expect(decide(local: "y", cloud: "y", history, isWhole: false) == .ready(.local))
        #expect(decide(local: nil, cloud: "y", history, isWhole: false) == .ready(.cloud))
    }

    @Test func aLocalSaveTheHistoryDoesNotKnowIsAsked() {
        #expect(decide(local: "q", cloud: "a1", [start, entry("a1", "a1", after: ["s0"], on: mac)]) == fork("cloud", "local"))
    }

    @Test func aCloudBehindWhatAnotherDeviceRecordedIsAsked() {
        let history = [start, entry("a1", "a1", after: ["s0"], on: mac)]
        #expect(decide(local: "s0", cloud: "s0", history, expected: "a1") == behind("older local", missing: "a1"))
        #expect(decide(local: "s0", cloud: "a1", history, expected: "a1") == .ready(.cloud))
        #expect(decide(local: "s0", cloud: "s0", [start], expected: "a1") == behind("local"))
    }

    @Test func aConvertedSaveOnTopOfWhatWasPlayedIsTakenWithoutAsking() {
        let history = [start, entry("a1", "a1", after: ["s0"], on: mac), entry("c", "c", after: ["a1"], on: mac, origin: .converted)]
        #expect(decide(local: "c", cloud: nil, history, expected: "a1") == .ready(.local))
        #expect(decide(local: "c", cloud: "a1", history, expected: "a1") == .ready(.local))
        #expect(decide(local: "s0", cloud: nil, history, expected: "a1") == behind("older local", missing: "c"))
    }

    @Test func aRecordedSaveTheHistoryDoesNotKnowIsAsked() {
        #expect(decide(local: "c", cloud: nil, [start, entry("c", "c", after: ["s0"], origin: .converted)], expected: "n") == behind("local"))
    }

    @Test func aMissingCloudSaveIsAskedOnlyWhenTheHistoryWentFurther() {
        #expect(decide(local: "s0", cloud: nil, [start]) == .ready(.local))
        #expect(decide(local: "s0", cloud: nil, [start, entry("a1", "a1", after: ["s0"], on: mac)]) == behind("older local", missing: "a1"))
        #expect(decide(local: nil, cloud: "a1", [start, entry("a1", "a1", after: ["s0"])]) == .ready(.cloud))
    }

    @Test func alwaysAskTurnsEveryDifferenceIntoAQuestion() {
        let history = [start, entry("a1", "a1", after: ["s0"], on: mac)]
        #expect(decide(local: "s0", cloud: "a1", history, alwaysAsk: true) == fork("cloud", "older local"))
        #expect(decide(local: "a1", cloud: "a1", history, alwaysAsk: true) == .ready(.local))
    }
}

@Suite struct SaveStartTests {
    private func start(_ digest: String, _ decision: SaveDecision, in history: [SaveLineageEntry], current: String? = nil, on device: DeviceRef = phone) -> (entry: SaveLineageEntry, isNew: Bool) {
        SaveLineage(history).start(taking: Digest(digest), by: decision, current: current, of: "0100f00d00010000", part: .player(.primary), device: device, peer: nil)
    }

    @Test func theHeadIsTakenEvenWhenAnOlderVersionHasALaterClock() {
        let history = [entry("s0", "x", at: 9_000), entry("y", "y", after: ["s0"]), entry("r", "x", after: ["y"], origin: .restored, source: "s0")]
        let taken = start("x", SaveDecision(choice: .local, here: "x"), in: history, current: "s0")
        #expect(taken.entry.id == "r" && !taken.isNew)
    }

    @Test func aSavePlayedOfflineGoesOnFromTheVersionThisDeviceWasOn() {
        let history = [entry("s0", "x"), entry("y", "y", after: ["s0"]), entry("r", "x", after: ["y"], origin: .restored, source: "s0", at: 9_000), entry("z", "z", after: ["r"], on: mac)]
        #expect(start("x", SaveDecision(choice: .offline), in: history, current: "s0").entry.id == "s0")
        #expect(start("x", SaveDecision(choice: .offline), in: history).entry.id == "r")
    }

    @Test func headsWithTheSameBytesBecomeOneLineOnEveryDevice() throws {
        let history = [entry("s0", "s0"), entry("a", "x", after: ["s0"], at: 9_000), entry("b", "x", after: ["s0"], on: mac)]
        let here = start("x", SaveDecision(choice: .local, here: "x", against: "x"), in: history, on: phone)
        let there = start("x", SaveDecision(choice: .local, here: "x", against: "x"), in: Array(history.reversed()), on: mac)
        #expect(here.isNew && there.isNew)
        #expect(here.entry.id == there.entry.id)
        #expect(here.entry.parents == ["a", "b"])
        #expect(SaveLineage(history + [here.entry]).heads == [here.entry])
        let next = SaveLineage(history + [here.entry, entry("c", "c", after: [here.entry.id])])
        #expect(next.heads.map(\.id) == ["c"])
    }

    @Test func aChoiceTakesEveryHeadWithTheChosenBytes() {
        let history = [entry("s0", "s0"), entry("a", "x", after: ["s0"]), entry("b", "x", after: ["s0"], on: mac), entry("c", "c", after: ["s0"], on: mac)]
        let chosen = start("x", SaveDecision(choice: .local, here: "x", against: "c", settles: ["a", "c"]), in: history)
        #expect(chosen.isNew && Set(chosen.entry.parents) == ["a", "b", "c"])
        #expect(SaveLineage(history).parents(replacing: "x", current: "s0") == ["s0", "a", "b"])
        #expect(SaveLineage(history).parents(replacing: "x", current: "a") == ["a", "b"])
    }

    @Test func aCloudSaveThatCannotBeReadIsNotTakenForNone() {
        func damaged(_ local: String?, expected: String? = nil) -> SaveCheck {
            .comparing(SaveReport(local: local.map(version), cloud: nil, cloudDamage: "half"), in: SaveLineage([entry("s0", "s0"), entry("a1", "a1", after: ["s0"], on: mac)]), expected: expected.map { Digest($0) })
        }
        func asked(_ offers: String..., missing: [String]) -> Check { .asked(Asked(kind: "damaged", offers: offers, missing: missing)) }
        #expect(Check(damaged("a1")) == asked("local", missing: []))
        #expect(Check(damaged("s0")) == asked("older local", missing: ["a1"]))
        #expect(Check(damaged(nil)) == asked(missing: []))
        #expect(decision(.local, damaged("s0", expected: "b1"))?.leavesOpen == ["a1", "b1"])

        let taken = decision(.local, damaged("a1"))
        #expect(taken?.holds(for: SaveReport(local: version("a1"), cloud: nil, cloudDamage: "half")) == true)
        #expect(taken?.holds(for: SaveReport(local: version("a1"), cloud: nil)) == false)
        #expect(taken?.holds(for: SaveReport(local: version("a1"), cloud: nil, cloudDamage: "more of it")) == false)
        #expect(SaveDecision(choice: .local, here: "a1").holds(for: SaveReport(local: version("a1"), cloud: nil, cloudDamage: "half")) == false)
    }
}
