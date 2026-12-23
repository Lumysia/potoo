import BurrowCore
import BurrowFake
import Foundation
import PotooAppModel
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ComposerModelTests {
    let model = ComposerModel()
    let first: Message
    let second: Message

    init() {
        let fake = FakeBurrow()
        first = fake.receive(.text("See you at nine"), from: fake.me)
        second = fake.receive(.text("Gate code"), from: fake.me)
    }

    @Test func editingLeavesTheMessageBeingWrittenAlone() {
        model.text = "Shall we"
        model.mode = .edit(first)
        #expect(model.text == "See you at nine")
        model.text = "See you at ten"
        model.mode = .message
        #expect(model.text == "Shall we")

        model.mode = .edit(first)
        model.text = "See you at ten"
        let edit = model.take()
        #expect(edit.text == "See you at ten" && edit.mode == .edit(first))
        #expect(model.mode == .message && model.text == "Shall we")
    }

    @Test func aMessageThatCouldNotGoComesBackBeforeWhatWasWrittenSince() {
        model.mode = .reply(first)
        model.text = "Yes!"
        let outgoing = model.take()
        #expect(model.mode == .message && model.text.isEmpty)
        model.text = "Bring snacks"
        model.putBack(outgoing)
        #expect(model.text == "Yes!\nBring snacks" && model.mode == .reply(first))
    }

    @Test func aMessageThatCouldNotGoWaitsBehindAnEdit() {
        model.text = "Yes!"
        let outgoing = model.take()
        model.mode = .edit(first)
        model.putBack(outgoing)
        #expect(model.text == "See you at nine" && model.mode == .edit(first))
        model.mode = .message
        #expect(model.text == "Yes!")
    }

    @Test func anEditThatFailedOpensAgainUnlessAnotherIsUnderWay() {
        model.mode = .edit(first)
        model.text = "See you at ten"
        let outgoing = model.take()
        model.text = "Bring snacks"
        model.putBack(outgoing)
        #expect(model.text == "See you at ten" && model.mode == .edit(first))
        #expect(model.take() == outgoing)
        #expect(model.text == "Bring snacks")

        model.mode = .edit(second)
        model.putBack(outgoing)
        #expect(model.text == "Gate code" && model.mode == .edit(second))
    }
}
