import Foundation
import PotooAppModel
import PotooTestWorld
import PotooFakes
import PotooInterface
import Testing

@Suite(.timeLimit(.minutes(1)))
struct LibraryModelTests {
    @Test func anEmptyLibraryLoadsWithNothingFeatured() async throws {
        let model = LibraryModel(services: try await TestWorld.services(.empty, deviceClass: .iPhone))
        await model.reload()
        #expect(model.isLoaded)
        #expect(model.games.isEmpty)
        #expect(model.featured == nil)
    }

    @Test func theLastPlayedGameIsFeaturedAndTheRestFollow() async throws {
        let model = LibraryModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        await model.reload()
        #expect(model.featured?.id == FakeSamples.lanternValley.title)
        #expect(model.grid.map(\.id) == [FakeSamples.harborRacers.title])
    }

    @Test func filteringShowsOnlyMatchesAndNoFeature() async throws {
        let model = LibraryModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        await model.reload()

        model.filter = .installed
        #expect(model.featured == nil)
        #expect(model.grid.map(\.id) == [FakeSamples.lanternValley.title])

        model.filter = .all
        model.searchText = "  harbor "
        #expect(model.grid.map(\.id) == [FakeSamples.harborRacers.title])
    }

    @Test func orderingByNameDropsTheFeature() async throws {
        let model = LibraryModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        await model.reload()
        model.order = .name
        #expect(model.featured == nil)
        #expect(model.grid.map(\.name) == ["Harbor Racers", "Lantern Valley"])
    }

    @Test func aGameAddedElsewhereShowsUpWithoutAReload() async throws {
        let world = try await FakeScenario.standard()
        let model = LibraryModel(services: TestWorld.services(on: world.device))
        let following = Task { await model.follow() }
        defer { following.cancel() }
        try await world.device.library.add(FakeSamples.harborRacers, from: FakeScenario.hostPerson)
        try await waitUntil { model.games.contains { $0.id == FakeSamples.harborRacers.title } }
    }

    @Test func aGameGetsItsHostsCoverOnceFetched() async throws {
        let world = try await FakeScenario.standard()
        let model = LibraryModel(services: TestWorld.services(on: world.device))
        let following = Task { await model.follow() }
        defer { following.cancel() }
        try await waitUntil { model.games.first { $0.id == FakeSamples.lanternValley.title }?.cover != nil }
        let cover = try #require(model.games.first { $0.id == FakeSamples.lanternValley.title }?.cover)
        #expect(try Data(contentsOf: cover) == FakeSamples.coverArt(of: FakeSamples.lanternValley))
        #expect(model.games.first { $0.id == FakeSamples.harborRacers.title }?.cover == nil)
    }
}

func waitUntil(_ condition: @MainActor () -> Bool) async throws {
    let clock = ContinuousClock()
    let deadline = clock.now + .seconds(5)
    while !condition() {
        guard clock.now < deadline else {
            Issue.record("Timed out waiting")
            return
        }
        try await Task.sleep(for: .milliseconds(10))
    }
}
