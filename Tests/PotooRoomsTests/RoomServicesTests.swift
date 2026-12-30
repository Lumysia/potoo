import Foundation
import PotooFakes
import PotooInterface
import PotooRooms
import Testing

struct RoomServicesTests {
    private let one = FakeRoomServer(services: ["one"], port: 1)
    private let two = FakeRoomServer(services: ["two"], port: 2)
    private let caller = LANEndpoint(LANAddress(10, 13, 0, 2), 50000)
    private var both: RoomServices { RoomServices([one, two]) }

    private func room(_ services: Set<OnlineService>, in room: RoomRef = "room") -> RoomServerConfiguration {
        RoomServerConfiguration(room: room, title: "ONE-GAME", services: services)
    }

    @Test func aRoomRunsOnlyWhatItsGameNeeds() async throws {
        let services = both
        try await services.start(room(["two"]))
        #expect(await !one.isRunning())
        #expect(await two.isRunning())
        await services.stop()
        #expect(await !two.isRunning())
        #expect(await !services.isRunning())
    }

    @Test func aGameThatNeedsNoServiceKeepsNoRoomBusy() async throws {
        let services = both
        try await services.start(room([]))
        #expect(await !services.isRunning())
        try await services.start(room(["one"], in: "other"))
        #expect(await one.isRunning())
    }

    @Test func aStreamGoesToTheServerThatAnswersOnItsPort() async throws {
        let services = both
        try await services.start(room(["one", "two"]))
        _ = try await services.connect(from: caller, port: 2)
        #expect(await one.clients.isEmpty)
        #expect(await two.clients.count == 1)
        await #expect(throws: Reason.notFound) { _ = try await services.connect(from: caller, port: 3) }
    }

    @Test func aServiceThisVersionLacksStartsNothing() async throws {
        let services = both
        await #expect(throws: Reason.self) { try await services.start(room(["one", "three"])) }
        #expect(await !one.isRunning())
    }

    @Test func oneThatCannotStartLeavesNoneRunning() async throws {
        let services = both
        try await two.start(room(["two"]))
        await #expect(throws: Reason.busy) { try await services.start(room(["one", "two"])) }
        #expect(await !one.isRunning())
        #expect(await !services.isRunning())
    }

    @Test(arguments: [["one"], ["two"]] as [Set<OnlineService>])
    func aSecondRoomIsBusyWhateverItsGameNeeds(second: Set<OnlineService>) async throws {
        let services = both
        try await services.start(room(["one"]))
        await #expect(throws: Reason.busy) { try await services.start(room(second, in: "other")) }
        #expect(await !two.isRunning())
        await services.stop()
        #expect(await !one.isRunning())
        try await services.start(room(second, in: "other"))
        #expect(await services.isRunning())
    }

    @Test func aRoomStartedTwiceKeepsRunning() async throws {
        let services = both
        try await services.start(room(["one"]))
        try await services.start(room(["one"]))
        #expect(await one.isRunning())
    }

    @Test func onlyTheServersOfTheRoomAnswerItsPackets() throws {
        let lan = LANPlan(address: LANAddress(10, 13, 0, 1), prefixLength: 24, server: nil, natCheck: [LANAddress(10, 13, 0, 2), LANAddress(10, 13, 0, 3)])
        let packet = LANDatagram(from: LANEndpoint(lan.address, 50000), to: LANEndpoint(lan.natCheck[0], FakeRoomServer.natCheckPort), payload: Data([1]))
        #expect(both.responder(for: lan, services: []).fromGame(packet) == nil)
        #expect(RoomServices([one]).responder(for: lan, services: ["two"]).fromGame(packet) == nil)
        #expect(both.responder(for: lan, services: ["two"]).fromGame(packet) != nil)
    }

    @Test func recordsOfEveryServerAreHeard() async throws {
        let services = both
        var kept = services.kept().makeAsyncIterator()
        try await services.start(room(["one", "two"]))
        await one.change(FakeRoomServer.score(1, on: "a", account: "mira"))
        #expect(await kept.next()?.key == "score/a")
        await two.change(FakeRoomServer.score(2, on: "b", account: "mira"))
        #expect(await kept.next()?.key == "score/b")
    }
}
