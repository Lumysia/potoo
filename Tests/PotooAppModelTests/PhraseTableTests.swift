import PotooAppModel
import Testing

struct PhraseTableTests {
    let table = PhraseTable(phrases: ["queue", "extract %@", "extract DLC", "%@: compiling", "%@: merging %@ batches", "%@: %@", "check %@ files"])

    @Test func fixedTextIsItsOwnRow() {
        #expect(table.match("queue") == .init(phrase: "queue", values: []))
        #expect(table.match("extract DLC") == .init(phrase: "extract DLC", values: []))
    }

    @Test func valuesAreTakenOutOfTheText() {
        #expect(table.match("extract v65536") == .init(phrase: "extract %@", values: ["v65536"]))
        #expect(table.match("check v65536 files") == .init(phrase: "check %@ files", values: ["v65536"]))
        #expect(table.match("arm64: merging 3 batches") == .init(phrase: "%@: merging %@ batches", values: ["arm64", "3"]))
    }

    @Test func theMostSpecificRowWins() {
        #expect(table.match("arm64: compiling") == .init(phrase: "%@: compiling", values: ["arm64"]))
        #expect(table.match("arm64: render") == .init(phrase: "%@: %@", values: ["arm64", "render"]))
    }

    @Test func otherTextHasNoRow() {
        #expect(table.match("something new") == nil)
        #expect(table.match("extract ") == nil)
    }
}
