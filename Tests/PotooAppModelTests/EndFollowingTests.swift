import BurrowCore
import BurrowFake
import Foundation
import PotooAppModel
import Testing

@Suite(.timeLimit(.minutes(1)))
struct EndFollowingTests {
    private func viewport(_ top: Double, height: Double = 600, of content: Double = 2000) -> EndFollowing.Viewport {
        EndFollowing.Viewport(top: top, height: height, contentHeight: content)
    }

    @Test func onlyScrollingUpLeavesTheEnd() {
        var following = EndFollowing()
        func moved(from old: EndFollowing.Viewport, to new: EndFollowing.Viewport) -> Bool { following.moved(from: old, to: new) }
        #expect(!moved(from: viewport(1400), to: viewport(1400, of: 2100)))
        #expect(following.isFollowing, "a new message moves the end, not the reader")
        #expect(moved(from: viewport(1500, of: 2100), to: viewport(1500, height: 300, of: 2100)), "the keyboard came up")
        #expect(!moved(from: viewport(1500, of: 2100), to: viewport(1200, of: 2100)))
        #expect(!following.isFollowing)
        #expect(!moved(from: viewport(1200, of: 2100), to: viewport(1200, height: 300, of: 2100)), "earlier messages stay where they are")
        #expect(!moved(from: viewport(1200, of: 2100), to: viewport(1400, of: 2100)))
        #expect(!following.isFollowing, "not there yet")
        #expect(!moved(from: viewport(1400, of: 2100), to: viewport(1500, of: 2100)))
        #expect(following.isFollowing)
    }

    @MainActor
    @Test func aReaderOfEarlierMessagesIsOnlyMovedByTheirOwnNewMessage() throws {
        let fake = FakeBurrow()
        let messages = ["One", "Two", "Three"].map { fake.receive(.text($0), from: fake.me) }
        let friend = try #require(fake.burrow.friends.directory.friends.first).id
        let mine = ConversationLayout.rows(for: messages, me: fake.me, isGroup: false)
        let theirs = ConversationLayout.rows(for: messages, me: friend, isGroup: false)
        let before = ConversationRow.ID.message(messages[1].id)
        var following = EndFollowing()
        #expect(following.follows(from: before, in: theirs))
        _ = following.moved(from: viewport(1400), to: viewport(400))
        #expect(!following.follows(from: before, in: theirs))
        #expect(following.follows(from: before, in: mine))
        #expect(!following.follows(from: .message(messages[2].id), in: Array(mine.dropLast())), "the last message was deleted")
    }
}
