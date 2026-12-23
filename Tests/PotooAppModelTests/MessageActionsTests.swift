import BurrowCore
import BurrowFake
import Foundation
import PotooAppModel
import PotooFakes
import PotooTestWorld
import PotooInterface
import PotooTestSupport
import Testing

@Suite(.timeLimit(.minutes(1)))
struct MessageActionsTests {
    private func world() async throws -> (FriendsModel, Burrow, Scope) {
        let fake = FakeBurrow()
        let app = AppModel(services: TestWorld.services(on: try await FakeScenario.preview(deviceClass: .iPhone).device, burrow: .ready(fake.burrow)))
        let burrow = try #require(app.identity.burrow)
        let friend = try #require(burrow.friends.directory.friends.first).id
        return (app.friends(on: burrow), burrow, .pair(friend))
    }

    private func sent(_ text: String, in scope: Scope, by model: FriendsModel, replying: MessageID? = nil) async throws -> Message {
        #expect(await model.send(text, media: MediaSelection(limit: 1), to: scope, replying: replying))
        let view = await model.open(scope)
        return try #require(view.messages.last { $0.content == .text(text) })
    }

    @Test func aMessageOffersOnlyWhatBurrowCanDoWithIt() async throws {
        let (model, burrow, scope) = try await world()
        let mine = try await sent("See you at nine", in: scope, by: model)
        let all = MessageActions(mine, me: burrow.identity.me)
        #expect(all.canReply && all.canEdit && all.canUnsend && all.canSave && all.copyText == "See you at nine")

        var theirs: Message?
        for friend in burrow.friends.directory.friends where theirs == nil {
            theirs = await model.open(.pair(friend.id)).messages.first { $0.sender != burrow.identity.me && $0.content != .retracted }
        }
        let incoming = try #require(theirs)
        let others = MessageActions(incoming, me: burrow.identity.me)
        #expect(others.canReply && !others.canEdit && !others.canUnsend)

        let saved = try await sent("Gate code", in: .own, by: model)
        #expect(!MessageActions(saved, me: burrow.identity.me).canSave)
    }

    @Test func aReplyCarriesTheMessageItAnswers() async throws {
        let (model, _, scope) = try await world()
        let first = try await sent("Tonight?", in: scope, by: model)
        let answer = try await sent("Yes!", in: scope, by: model, replying: first.id)
        #expect(answer.replyTo == first.id)
        #expect(ComposerMode.reply(first).replyTarget == first.id && ComposerMode.message.replyTarget == nil)
    }

    @Test func editingUnsendingAndDeletingChangeTheChat() async throws {
        let (model, burrow, scope) = try await world()
        let message = try await sent("Frist draft", in: scope, by: model)
        #expect(await model.edit(message, to: "First draft"))
        let view = await model.open(scope)
        try await eventually { view.messages.contains { $0.id == message.id && $0.content == .text("First draft") && $0.isEdited } }
        #expect(!(await model.edit(message, to: "  ")))

        await model.unsend(message)
        try await eventually { view.messages.contains { $0.id == message.id && $0.content == .retracted } }
        let gone = try #require(view.messages.first { $0.id == message.id })
        let actions = MessageActions(gone, me: burrow.identity.me)
        #expect(!actions.canReply && !actions.canUnsend && !actions.canEdit && !actions.canSave && actions.copyText == nil)

        await model.deleteForMe(gone)
        try await eventually { !view.messages.contains { $0.id == message.id } }
    }

    @Test func savingPutsACopyInSavedMessages() async throws {
        let (model, _, scope) = try await world()
        let message = try await sent("Worth keeping", in: scope, by: model)
        await model.saveToSavedMessages(message)
        try await eventually { model.savedMessages?.last?.content == .text("Worth keeping") }
    }
}
