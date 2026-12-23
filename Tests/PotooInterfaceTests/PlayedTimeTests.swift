import Foundation
import PotooInterface
import Testing

struct PlayedTimeTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        calendar.firstWeekday = 2
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute))!
    }

    private func record(_ start: Date?, _ end: Date, on device: String = "a") -> PlayRecord {
        PlayRecord(
            session: SessionID(UUID().uuidString), title: TitleID("0100000000010000"), device: DeviceRef(device),
            gameBuild: GameBuildID("b"), started: start ?? end, playable: start, ended: end, outcome: .exited
        )
    }

    @Test
    func playAcrossMidnightCountsInEachDayAndOneWeek() {
        let records = [record(date(3, 23, 30), date(4, 1)), record(date(4, 20), date(4, 21))]
        #expect(records.playTime(by: .day, in: calendar) == [
            PlayedPeriod(start: date(4, 0), byDevice: ["a": .seconds(7200)]),
            PlayedPeriod(start: date(3, 0), byDevice: ["a": .seconds(1800)]),
        ])
        #expect(records.playTime(by: .weekOfYear, in: calendar) == [PlayedPeriod(start: date(2, 0), byDevice: ["a": .seconds(9000)])])
    }

    @Test
    func timeOnTwoDevicesAtOnceCountsOnceAndASessionThatNeverShowedAFrameNotAtAll() {
        let records = [
            record(date(5, 10), date(5, 12)), record(date(5, 11), date(5, 13), on: "b"),
            record(date(5, 10, 30), date(5, 11), on: "b"), record(nil, date(6, 9)),
        ]
        #expect(records.playTime == .seconds(3 * 3600))
        #expect(records.playTime(by: .day, in: calendar) == [PlayedPeriod(start: date(5, 0), byDevice: ["a": .seconds(2 * 3600), "b": .seconds(3600)])])
    }

    @Test
    func playFromSundayNightIntoMondayCountsInBothWeeks() {
        let weeks = [record(date(8, 22), date(9, 2))].playTime(by: .weekOfYear, in: calendar)
        #expect(weeks == [PlayedPeriod(start: date(9, 0), byDevice: ["a": .seconds(7200)]), PlayedPeriod(start: date(2, 0), byDevice: ["a": .seconds(7200)])])
    }
}
