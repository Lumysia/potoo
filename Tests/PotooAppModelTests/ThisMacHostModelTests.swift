import Foundation
import PotooAppModel
import PotooFakes
import Testing

@Suite(.timeLimit(.minutes(1)))
struct ThisMacHostModelTests {
    @Test func pipelineArchivesAreOffUntilThePersonTurnsThemOn() async {
        let model = ThisMacHostModel(host: FakeThisMacHost())
        await model.reload()
        #expect(model.makesPipelineArchives == false)

        await model.setMakesPipelineArchives(true)
        #expect(model.makesPipelineArchives)
        await model.setMakesPipelineArchives(false)
        #expect(model.makesPipelineArchives == false)
        #expect(model.failure == nil)
    }
}
