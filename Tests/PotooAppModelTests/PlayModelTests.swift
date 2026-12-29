import Foundation
import PotooAppModel
import PotooTestWorld
import PotooFakes
import PotooInterface
import PotooTestSupport
import Testing

@Suite(.timeLimit(.minutes(1)))
struct PlayModelTests {
    let lantern = FakeSamples.lanternValley

    @Test func aGameThatPlaysWithOthersOpensThePanelAndPlaysOfflineFromIt() async throws {
        let services = try await TestWorld.services(.standard, deviceClass: .iPhone)
        let model = PlayModel(services: services)
        guard case .choose = await model.action(for: lantern.title) else {
            Issue.record("Expected the Play panel for a game with online play")
            return
        }
        await model.play(lantern.title)
        #expect(model.panel?.name == "Lantern Valley")
        #expect(model.panel?.options.together == .available)

        await model.playOffline()
        #expect(model.panel == nil)
        #expect(model.failure == nil)
        #expect(await services.sessions.current()?.title == lantern.title)
    }

    @Test func thePassOfTheRoomThisDeviceHostsShowsThatRoomInsteadOfJoiningIt() async throws {
        let services = try await TestWorld.services(.standard, deviceClass: .iPhone)
        let model = PlayModel(services: services)
        await model.play(lantern.title)
        let room = try #require(await model.openRoom(access: .inviteOnly, capacity: 4))
        let pass = try #require(await services.rooms.state(of: room)?.hosting?.pass)
        model.closePanel()

        #expect(await model.join(pass) == nil)
        #expect(model.panel?.opening == .room(room))
        #expect(model.failure == nil)
        #expect(await services.sessions.current() == nil)
    }

    @Test func aLinkFromOutsideNeverStartsAGameOrJoinsARoomOnItsOwn() async throws {
        let app = AppModel(services: try await TestWorld.services(.standard, deviceClass: .iPhone))
        await app.library.reload()
        let pass = RoomPass(room: "a-strangers", ticket: Data(), title: lantern.title, gameName: "Anything", compatibility: try await app.services.sessions.compatibility(of: lantern.title))
        for route in [AppRoute.play(lantern.title), .join(pass)] {
            app.confirming = nil
            app.open(route.url)
            #expect(app.confirming == .linked(route))
            try await Task.sleep(for: .milliseconds(50))
            #expect(app.play.panel == nil)
            #expect(app.play.failure == nil)
            #expect(await app.services.sessions.current() == nil)
        }
        app.open(.play(lantern.title))
        try await eventually { app.play.panel != nil }
    }

    @Test func aGameNotOnThisDeviceSaysWhyInsteadOfStarting() async throws {
        let model = PlayModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        await model.play(FakeSamples.harborRacers.title)
        #expect(model.panel == nil)
        #expect(model.failure?.code == Reason.notInstalled.code)
    }

    @Test func aSaveQuestionWaitsForThePlayer() async throws {
        let prompts = LaunchPrompts()
        let local = SaveVersion(digest: "fake:1", modified: Date(), device: "phone")
        let question = SaveQuestion.fork(heads: [], local: local, cloud: SaveVersion(digest: "fake:2", modified: Date(), device: "mac"), against: "fake:2")
        let answer = Task { await prompts.answer(question, about: .player) }
        try await eventually { prompts.current == .save(question, .player) }
        prompts.choose(.cloud)
        #expect(await answer.value == .cloud)
        #expect(prompts.current == nil)
    }

    @Test func dismissingAWarningStopsTheLaunch() async throws {
        let prompts = LaunchPrompts()
        let answer = Task { await prompts.proceed(despite: .playingElsewhere) }
        try await eventually { prompts.current == .warning(.playingElsewhere) }
        prompts.dismiss()
        #expect(await answer.value == false)
    }
}
