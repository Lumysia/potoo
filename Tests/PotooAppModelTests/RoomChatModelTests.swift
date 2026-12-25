import Foundation
import PotooFakes
import PotooInterface
import PotooTestSupport
import PotooTestWorld
import Testing
@testable import PotooAppModel

@Suite(.timeLimit(.minutes(1)))
struct RoomChatModelTests {
    let lantern = FakeSamples.lanternValley

    @Test func theChatIsThereWhileTheRoomIsAndSendsWhatIsWritten() async throws {
        let services = try await TestWorld.services(.standard, deviceClass: .mac)
        let play = PlayModel(services: services)
        let following = Task { await play.followNow() }
        defer { following.cancel() }
        #expect(play.chat == nil)
        await play.play(lantern.title)
        let id = try #require(await play.openRoom(access: .allFriends, capacity: 4))
        try await eventually { play.chat?.room == id }
        let chat = try #require(play.chat)
        #expect(chat.latest == nil)
        #expect(!chat.canSend)

        chat.draft = "  aurora first "
        #expect(chat.canSend)
        await chat.send()
        #expect(chat.draft.isEmpty)
        chat.draft = "ready"
        await chat.send()
        try await eventually { chat.lines.map(\.body) == [.text("aurora first"), .text("ready")] }
        #expect(chat.latest?.body == .text("ready"))
        #expect(chat.unread == 0)
        #expect(play.chat === chat)

        await services.rooms.close(id)
        try await eventually { play.chat == nil }
        chat.draft = "too late"
        await chat.send()
        #expect(chat.failure == .roomClosed)
        #expect(chat.draft == "too late")
    }
}
