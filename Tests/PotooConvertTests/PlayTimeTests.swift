import Foundation
import PotooInterface
import Testing
@testable import PotooConvert

private let title = Names.title
private let other = Names.other

private func macHistory(_ snap: Snap, _ days: [String: [String: Double]]) {
    var games: [String: Any] = [:]
    for (game, perDay) in days { games[game] = ["seconds": perDay.values.reduce(0, +), "sessions": 1, "dailySeconds": perDay] }
    snap.device("mac").writeMac("Application Support/NS Port Builder/play-sessions.json", String(decoding: jsonData(["schema": 1, "games": games]), as: UTF8.self))
}

private func phoneHistory(_ snap: Snap, _ days: [String: [String: Double]]) {
    var games: [String: Any] = [:]
    for (game, perDay) in days { games[game] = ["seconds": perDay.values.reduce(0, +), "sessions": 1, "dailySeconds": perDay] }
    snap.device("phone").write("Documents/play-history.json", String(decoding: jsonData(["schema": 1, "games": games]), as: UTF8.self))
}

private func counted(_ sessions: [PlannedPlaySession]) -> TimeInterval {
    var total: TimeInterval = 0
    var reach: Date?
    for session in sessions.sorted(by: { $0.started < $1.started }) {
        let from = max(session.started, reach ?? session.started)
        if session.ended > from { total += session.ended.timeIntervalSince(from) }
        reach = max(reach ?? session.ended, session.ended)
    }
    return total
}

@Suite struct PlayTimeTests {
    @Test func dayTotalsOnTwoDevicesLayEndToEndAndKeepEverySecond() throws {
        let snap = Snap(people: [Names.ada], devices: [Names.mac, Names.phone], timeZone: "Europe/Paris")
        macHistory(snap, [title: ["2026-12-01": 3600, "2026-12-02": 1800], other: ["2026-12-01": 900]])
        phoneHistory(snap, [title: ["2026-12-01": 600]])
        let play = try snap.plan().person("ada").play
        #expect(play.sessions.count == 4)
        #expect(counted(play.sessions) == 3600 + 1800 + 900 + 600)
        let first = play.sessions.filter { $0.day == "2026-12-01" }
        #expect(first.map(\.oldDevice) == ["mac", "mac", "phone"])
        #expect(first.map(\.title.rawValue) == [title, other, title])
        for (left, right) in zip(first, first.dropFirst()) { #expect(left.ended == right.started) }
        #expect(first[0].started == Date(timeIntervalSince1970: 1_796_079_600))
        #expect(play.timeZone == "Europe/Paris")
    }

    @Test func theFixedDeviceOrderIsTheManifestOrder() throws {
        let snap = Snap(people: [Names.ada], devices: [Names.phone, Names.mac])
        macHistory(snap, [title: ["2026-12-01": 100]])
        phoneHistory(snap, [title: ["2026-12-01": 200]])
        let sessions = try snap.plan().person("ada").play.sessions
        #expect(sessions.map(\.oldDevice) == ["phone", "mac"])
    }

    @Test func aDayLongerThanTwentyFourHoursSpillsIntoTheNextAndIsAQuestion() throws {
        let snap = Snap(people: [Names.ada], devices: [Names.mac, Names.phone])
        macHistory(snap, [title: ["2026-12-01": 80_000, "2026-12-02": 10]])
        phoneHistory(snap, [title: ["2026-12-01": 20_000]])
        let plan = try snap.plan()
        let sessions = plan.person("ada").play.sessions.sorted { $0.started < $1.started }
        #expect(counted(sessions) == 100_010)
        #expect(sessions.last?.started == sessions[1].ended)
        #expect(plan.questions(.dayLongerThan24Hours).count == 1)
    }

    @Test func secondsWithNoDayAreAQuestionNotInventedTime() throws {
        let snap = Snap(people: [Names.ada], devices: [Names.mac])
        snap.device("mac").writeMac("Application Support/NS Port Builder/play-sessions.json", String(decoding: jsonData(["schema": 1, "games": [title: ["seconds": 1000, "sessions": 2, "dailySeconds": ["2026-12-01": 400]]]]), as: UTF8.self))
        let plan = try snap.plan()
        #expect(plan.person("ada").play.sessions.count == 1)
        #expect(plan.person("ada").play.totals.first?.undatedSeconds == 600)
        #expect(plan.questions(.playTimeWithoutDays).count == 1)
    }

    @Test func aBadDayKeyIsANoteAndTheOthersAreKept() throws {
        let snap = Snap(people: [Names.ada], devices: [Names.mac])
        macHistory(snap, [title: ["2026-12-01": 60, "yesterday": 50, "2026-13-40": 40]])
        let plan = try snap.plan()
        #expect(plan.person("ada").play.sessions.map(\.day) == ["2026-12-01"])
        #expect(plan.notes.contains { $0.path == "yesterday" })
        #expect(plan.notes.contains { $0.path == "2026-13-40" })
    }

    @Test func sessionIdsAreStableAndUnique() throws {
        let snap = Snap(people: [Names.ada], devices: [Names.mac, Names.phone])
        macHistory(snap, [title: ["2026-12-01": 100, "2026-12-02": 100]])
        phoneHistory(snap, [title: ["2026-12-01": 100]])
        let first = try snap.plan().person("ada").play.sessions.map(\.session)
        let second = try snap.plan().person("ada").play.sessions.map(\.session)
        #expect(first == second)
        #expect(Set(first).count == 3)
    }

    @Test func aPlannedSessionBecomesAPlayRecordThatCountsItsFullTime() throws {
        let snap = Snap(people: [Names.ada], devices: [Names.mac])
        macHistory(snap, [title: ["2026-12-01": 1234.5]])
        let session = try #require(try snap.plan().person("ada").play.sessions.first)
        let record = session.record(device: DeviceRef("new-mac"), gameBuild: GameBuildID("b1"))
        #expect(record.played == .milliseconds(1_234_500))
        #expect(record.title == TitleID(title))
        #expect(record.outcome == .exited)
        #expect(record.recordKey == session.session.rawValue)
    }

    @Test func aDeviceWithNoOwnerKeepsItsHistoryOutOfEveryone() throws {
        let snap = Snap(people: [Names.ada], devices: [Names.mac, ManifestDevice(id: "tablet", kind: .ipad)])
        snap.device("tablet").write("Documents/play-history.json", String(decoding: jsonData(["schema": 1, "games": [title: ["seconds": 50, "dailySeconds": ["2026-12-01": 50]]]]), as: UTF8.self))
        let plan = try snap.plan()
        #expect(plan.unassigned.play.first?.device == "tablet")
        #expect(plan.questions(.deviceWithoutOwner).count == 1)
        #expect(plan.person("ada").play.sessions.isEmpty)
    }

    @Test func eachPersonHasTheirOwnTimeZoneAndTimeline() throws {
        let snap = Snap(people: [Names.ada, ManifestPerson(id: "ben", timeZone: "Asia/Tokyo")], devices: [Names.mac, ManifestDevice(id: "tablet", kind: .ipad, owner: "ben")], timeZone: "UTC")
        macHistory(snap, [title: ["2026-12-01": 60]])
        snap.device("tablet").write("Documents/play-history.json", String(decoding: jsonData(["schema": 1, "games": [title: ["seconds": 60, "dailySeconds": ["2026-12-01": 60]]]]), as: UTF8.self))
        let plan = try snap.plan()
        #expect(plan.person("ada").play.sessions.first?.started == Date(timeIntervalSince1970: 1_796_083_200))
        #expect(plan.person("ben").play.sessions.first?.started == Date(timeIntervalSince1970: 1_796_083_200 - 9 * 3600))
    }
}
