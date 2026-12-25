import Foundation
import PotooInterface
import Testing

struct RoomChatLogTests {
    let mira = RoomLine.Author(person: "mira", device: "mira-mac", name: "Mira")
    let ines = RoomLine.Author(person: "ines", device: "ines-phone", name: "Ines")
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func theHostsNumbersAreTheOrderHoweverLinesArrive() {
        var host = RoomChatLog(), guest = RoomChatLog()
        let lines = ["one", "two", "three"].compactMap { host.add(.text($0), by: mira, at: now) }
        for line in [lines[2], lines[0], lines[2], lines[1]] { _ = guest.take(line) }
        #expect(guest.chat(as: ines).lines.map(\.body) == [.text("one"), .text("two"), .text("three")])
        let tookTwice = guest.take(lines[0])
        #expect(!tookTwice)
    }

    @Test func aLineSentAgainIsSaidOnceAndNobodyElseCanUseItsId() throws {
        var host = RoomChatLog(), guest = RoomChatLog()
        let sent = guest.queue(.text("ready?"), at: now)
        let failed = guest.fail(sent)
        #expect(failed)
        #expect(guest.chat(as: ines).lines.map(\.delivery) == [.failed])
        let retried = guest.queueAgain(sent.id)
        let again = try #require(retried)
        let staleFailed = guest.fail(sent)
        #expect(!staleFailed)
        #expect(guest.chat(as: ines).lines.map(\.delivery) == [.sending])

        let accepted = host.add(sent.body, id: sent.id, by: ines, at: now)
        let first = try #require(accepted)
        let acceptedAgain = host.add(again.body, id: again.id, by: ines, at: now)
        #expect(acceptedAgain == first)
        let stolen = host.add(.text("mine"), id: sent.id, by: mira, at: now)
        #expect(stolen == nil)
        #expect(host.said == [first])
        let took = guest.take(first)
        #expect(took)
        #expect(guest.chat(as: ines).lines.map(\.delivery) == [.sent])
        let failedAfterwards = guest.fail(again)
        #expect(!failedAfterwards)
    }

    @Test func unreadIsWhatOthersSaidSinceYouCameInSpokeOrRead() {
        var log = RoomChatLog()
        _ = log.add(.text("before you"), by: mira, at: now)
        _ = log.add(.joined, by: ines, at: now)
        #expect(log.chat(as: ines).unread == 0)
        _ = log.add(.phrase(.ready), by: mira, at: now)
        _ = log.add(.left, by: mira, at: now)
        #expect(log.chat(as: ines).unread == 1)
        let markedRead = log.markRead()
        #expect(markedRead)
        let markedAgain = log.markRead()
        #expect(!markedAgain)
        #expect(log.chat(as: ines).unread == 0)
        _ = log.add(.text("two"), by: mira, at: now)
        #expect(log.chat(as: ines, hiding: ["mira"]).unread == 0)
        #expect(log.chat(as: ines, hiding: ["mira"]).lines.map(\.body) == [.joined])
        _ = log.add(.text("three"), by: ines, at: now)
        #expect(log.chat(as: ines).unread == 0)
    }

    @Test func aFloodStopsAtTheHostAndOldLinesGo() {
        var log = RoomChatLog()
        let taken = (0..<30).compactMap { log.add(.text("\($0)"), by: ines, at: now) }
        #expect(taken.count == RoomChatLog.burstLines)
        let fromSomeoneElse = log.add(.text("someone else"), by: mira, at: now)
        #expect(fromSomeoneElse != nil)
        let afterTheBurst = log.add(.text("later"), by: ines, at: now + RoomChatLog.burstTime)
        #expect(afterTheBurst != nil)

        var long = RoomChatLog(), guest = RoomChatLog()
        let lines = (0..<250).compactMap { long.add(.text("\($0)"), by: mira, at: now + Double($0)) }
        #expect(long.said.count == RoomChatLog.keptLines)
        #expect(long.said.first?.number == 51)
        for line in lines { _ = guest.take(line) }
        #expect(guest.said == long.said)
        let tookTrimmed = guest.take(lines[0])
        #expect(!tookTrimmed)
    }

    @Test func whatCanBeSaidIsTrimmedNotEmptyAndNotTooLong() throws {
        #expect(try RoomLine.Body.text("  hi\n").sayable() == .text("hi"))
        #expect(throws: Reason.malformed) { try RoomLine.Body.text(" \n").sayable() }
        #expect(throws: Reason.malformed) { try RoomLine.Body.joined.sayable() }
        #expect(throws: Reason.tooLarge) { try RoomLine.Body.text(String(repeating: "长", count: 1366)).sayable() }
    }
}
