import Foundation
import Testing
@testable import PotooConvert

private let household = Bundle.module.resourceURL!.appendingPathComponent("Fixtures/household", isDirectory: true)
private let title = "0100ABCD00000000"

@Suite struct HouseholdFixtureTests {
    @Test func theExampleSnapshotGivesTheExpectedPlan() throws {
        let plan = try Converter.plan(snapshotAt: household)
        #expect(plan.devices.map(\.id) == ["mac", "phone", "tablet"])
        #expect(plan.questions.isEmpty)

        let ada = plan.person("ada")
        #expect(ada.saves.count == 1)
        let save = try #require(ada.saves.first)
        #expect(save.chosen?.origin == .device)
        #expect(save.chosen?.source == "mac")
        #expect(save.chosen?.verdict == .localNewer)
        #expect(save.chosen?.folders == ["devices/mac/root/Users/ada/Library/Application Support/nxnative/\(title)/save"])
        #expect(save.alternatives.count == 2)
        #expect(save.gameName == "My Test")
        #expect(save.clean.status == .notClean)
        #expect(ada.consoleUsers.devices.map(\.high) == ["00112233aabbccdd", "99aabbccddeeff00"])
        #expect(ada.play.sessions.count == 3)
        #expect(ada.play.totals.reduce(0) { $0 + $1.seconds } == 3_600 + 1_800 + 600)
        #expect(Set(ada.settings.appWide.map(\.key)) == ["padMerge", "returnAfterPlay"])
        #expect(ada.settings.perGame.flatMap(\.choices).map(\.key).sorted() == ["DM_PAD_MAP", "DM_RUMBLE_GAIN"])
        #expect(ada.library.first?.customName == "My Test")
        #expect(ada.library.first?.mods == ["Hard Mode"])
        #expect(ada.library.first?.artwork.first?.present == true)

        let ben = plan.person("ben")
        #expect(ben.saves.map(\.title).sorted() == [title, "0100EF0100000000"])
        #expect(ben.settings.appWide.map(\.key).sorted() == ["audioMix", "touchSize"])
        #expect(plan.hashCheck.slotsWithBaseline == 2)
        #expect(plan.hashCheck.hashEqualsBaseline == 1)
    }

    @Test func theSummaryOfTheExampleReadsAsAPlan() throws {
        let text = PlanSummary.render(try Converter.plan(snapshotAt: household))
        #expect(text.contains("== Ada (ada) =="))
        #expect(text.contains("== Ben (ben) =="))
        #expect(text.contains("Questions (0)"))
        #expect(text.contains("not used: cloud container"))
    }
}
