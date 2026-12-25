import Foundation
import PotooAppModel
import PotooInterface
import Testing

@Suite(.timeLimit(.minutes(1)))
struct RoomChatLayoutTests {
    let mira = RoomLine.Author(person: "mira", device: "mira-mac", name: "Mira")
    let miraPhone = RoomLine.Author(person: "mira", device: "mira-phone", name: "Mira")
    let ines = RoomLine.Author(person: "ines", device: "ines-phone", name: "Ines")
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func line(_ author: RoomLine.Author, _ body: RoomLine.Body, after seconds: TimeInterval) -> RoomLine {
        RoomLine(id: UUID(), author: author, body: body, sent: start.addingTimeInterval(seconds), isMine: false, delivery: .sent)
    }

    private func runs(_ lines: [RoomLine]) -> [String] {
        RoomChatLayout.rows(for: lines).map { "\($0.startsRun ? "start" : "")-\($0.endsRun ? "end" : "")" }
    }

    @Test func linesOfOneSeatSayingThingsCloseTogetherMakeOneRun() {
        #expect(runs([
            line(mira, .text("lake path?"), after: 0),
            line(mira, .phrase(.ready), after: 20),
            line(mira, .text("going"), after: 40),
            line(ines, .phrase(.oneMinute), after: 50),
        ]) == ["start-", "-", "-end", "start-end"])
    }

    @Test func aNoteAPauseOrAnotherDeviceEndsARun() {
        #expect(runs([
            line(mira, .text("lake path?"), after: 0),
            line(ines, .joined, after: 10),
            line(mira, .text("hi"), after: 20),
            line(mira, .text("back"), after: 20 + RoomChatLayout.pause),
            line(miraPhone, .text("from the phone"), after: 30 + RoomChatLayout.pause),
        ]) == ["start-end", "start-end", "start-end", "start-end", "start-end"])
    }
}
