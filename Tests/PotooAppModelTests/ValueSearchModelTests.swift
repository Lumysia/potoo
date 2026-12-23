import Foundation
import PotooFakes
import PotooInterface
import PotooTestWorld
import Testing
@testable import PotooAppModel

@MainActor
struct ValueSearchModelTests {
    @Test
    func findsTheValueByNarrowingThenSetsHoldsAndSavesIt() async throws {
        let services = try await TestWorld.services(.preview, deviceClass: .mac)
        let installed = try #require(await services.installer.states().first { $0.current != nil })
        let build = try #require(installed.current?.artifact.gameBuild)
        let memory = FakeValueSearch()
        let model = ValueSearchModel(title: installed.title, search: memory, services: services)

        await model.load()
        #expect(model.state == nil)
        #expect(model.comparisons == ValueComparison.opening)
        #expect(!model.canSearch)

        model.text = "100"
        #expect(model.canSearch)
        await model.go()
        #expect(model.state == ValueSearchState(kind: .whole32, found: 2, kept: 2))
        #expect(model.places.map(\.id) == ["fixed+10", "heap+2a0"])
        #expect(model.comparisons == ValueComparison.allCases)

        await memory.set("heap+2a0", to: 90)
        model.comparison = .decreased
        #expect(model.canSearch)
        await model.go()
        #expect(model.places == [FoundPlace(id: "heap+2a0", isFixed: false, matched: "90", current: "90")])

        let place = try #require(model.places.first)
        #expect(await model.write("abc", to: place) == .valueInvalid)
        #expect(await model.write("999", to: place) == nil)
        #expect(await memory.value(at: "heap+2a0") == 999)
        #expect(model.places.first?.current == "999")

        #expect(await model.hold(place, at: "500") == nil)
        #expect(model.isHeld(place))
        await memory.set("heap+2a0", to: 1)
        #expect(await memory.value(at: "heap+2a0") == 500)

        #expect(await model.saveCheat(named: "", holding: "500", at: place) == .cheatNameInvalid)
        #expect(await model.saveCheat(named: "Coins", holding: "500", at: place) == nil)
        #expect(!model.isHeld(place))
        let cheats = try #require(services.cheats)
        let saved = try #require(try await cheats.cheats(of: installed.title, build: build).cheats.first { $0.name == "Coins" })
        #expect(saved.isOn && saved.isOwn && saved.code == "04000000 00000100 000001F4")

        await model.startOver()
        #expect(model.state == nil && model.places.isEmpty)
        #expect(model.comparison == .equal)
    }

    @Test
    func tooManyPlacesAreNarrowedByAValueOnly() async throws {
        let services = try await TestWorld.services(.preview, deviceClass: .mac)
        let installed = try #require(await services.installer.states().first { $0.current != nil })
        let memory = FakeValueSearch(keeps: 1)
        let model = ValueSearchModel(title: installed.title, search: memory, services: services)
        model.text = "100"
        await model.go()
        #expect(model.state?.hasTooMany == true)
        #expect(model.places.isEmpty)
        #expect(model.comparisons == ValueComparison.opening)
        await memory.set("heap+2a0", to: 90)
        model.text = "90"
        await model.go()
        #expect(model.state == ValueSearchState(kind: .whole32, found: 1, kept: 1))
        #expect(model.places.map(\.id) == ["heap+2a0"])
    }

    @Test
    func aSearchLeftRunningShowsAgainAndEndsWithTheGame() async throws {
        let services = try await TestWorld.services(.preview, deviceClass: .mac)
        let installed = try #require(await services.installer.states().first { $0.current != nil })
        let memory = FakeValueSearch()
        _ = try await memory.search(.decimal64, .greater, value: "12")
        let model = ValueSearchModel(title: installed.title, search: memory, services: services)
        await model.load()
        #expect(model.kind == .decimal64)
        #expect(model.places.map(\.current) == ["100.0", "100.0", "12.5"])
        await memory.end()
        await model.go()
        #expect(model.failure == .sessionEnded)
    }
}
