import Foundation
import PotooAppModel
import PotooFakes
import PotooInterface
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

    @Test func foldersAreKeptWhileTheHostIsOffAndBuildsGoToTheDefaultUntilChosen() async {
        let model = ThisMacHostModel(host: FakeThisMacHost())
        let games = URL(fileURLWithPath: "/Volumes/Disk/Games", isDirectory: true)
        await model.addGameFolders([games, games.appendingPathComponent("Puzzle", isDirectory: true)])
        #expect(model.isOn == false)
        #expect(model.folders?.games.map(\.folder.path) == ["/Volumes/Disk/Games"])
        #expect(model.folders?.outputIsDefault == true)

        let builds = URL(fileURLWithPath: "/Volumes/Disk/Builds", isDirectory: true)
        await model.setOutput(builds)
        #expect(model.folders?.output == builds)
        await model.setOutput(nil)
        #expect(model.folders?.outputIsDefault == true)
        await model.removeGameFolder(games)
        #expect(model.folders?.games.isEmpty == true)
    }

    @Test func thePageFollowsWhatTheHostFinds() async throws {
        let host = FakeThisMacHost()
        let model = ThisMacHostModel(host: host)
        let games = URL(fileURLWithPath: "/Volumes/Disk/Games", isDirectory: true)
        await model.addGameFolders([games])
        let following = Task { await model.follow() }
        defer { following.cancel() }
        await host.find(GameFolderReport(path: games.path, files: 5, games: 2))
        for _ in 0..<500 where model.folders?.games.first?.found?.games != 2 {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(model.folders?.games.first?.found == GameFolderReport(path: games.path, files: 5, games: 2))
    }
}

extension ThisMacHostModelTests {
    @Test func theOwnerAnswersPeopleWhoAskToUseTheHost() async {
        let host = FakeThisMacHost()
        let model = ThisMacHostModel(host: host)
        await host.ask(HostPerson(id: "guest", name: "Guest", isAllowed: false))
        await model.reload()
        #expect(model.people.isEmpty)

        await model.turnOn()
        #expect(model.people == [HostPerson(id: "guest", name: "Guest", isAllowed: false)])
        await model.answer(model.people[0], allow: true)
        #expect(model.people == [HostPerson(id: "guest", name: "Guest", isAllowed: true)])
        await model.answer(model.people[0], allow: false)
        #expect(model.people.isEmpty)

        await host.ask(HostPerson(id: "stranger", name: "Stranger", isAllowed: false))
        await model.reload()
        await model.answer(model.people[0], allow: false)
        #expect(model.people.isEmpty)
        #expect(model.failure == nil)
    }
}
