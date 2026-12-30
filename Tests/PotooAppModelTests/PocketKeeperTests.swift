import BurrowCore
import BurrowFake
import Foundation
import PotooBell
import PotooBurrow
import PotooFakes
import PotooInterface
import PotooTestSupport
import PotooTestWorld
import Testing
@testable import PotooAppModel

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct PocketKeeperTests {
    @Test func theExtensionReadsWhatTheAppKeepsAndNeitherShowsAMessageTwice() async throws {
        let fake = FakeBurrow()
        let (app, device, place) = try await app(.ready(fake.burrow))
        let running = Task { await app.run() }
        defer { running.cancel() }
        let friend = try #require(fake.burrow.friends.directory.friends.first { !$0.isMuted })
        let player = TestWorld.player.id
        try await eventually { place.secrets.reader(of: player) != nil && place.pocket.all().first?.friends.contains { $0.id == friend.id } == true }

        let kept = try #require(place.pocket.all().first?.friends.first { $0.id == friend.id })
        #expect(kept.name == friend.displayName)
        #expect(place.pocket.picture(try #require(kept.picture)) != nil)

        let rung = fake.receive(.text("Ready?"), from: friend.id)
        guard case .note(let note) = BellDesk(place).open(try #require(fake.bell(for: rung))) else { Issue.record("not shown"); return }
        #expect(note.link == AppRoute.chat(PersonRef(friend.id)).url)
        #expect(!note.isRepeat)
        try await Task.sleep(for: .milliseconds(600))
        #expect(await device.notifier.thread(rung.id.scope.thread) == nil)

        let shown = fake.receive(.text("Starting"), from: friend.id)
        try await eventually { await device.notifier.thread(shown.id.scope.thread) != nil }
        #expect(!place.pocket.claim(shown.id, for: player))
        let unread = fake.burrow.conversations.list.unreadTotal
        try await eventually { await device.notifier.badge == unread }

        try await fake.burrow.friends.setMuted(true, friend.id)
        try await eventually { place.pocket.all().first?.friends.first { $0.id == friend.id }?.isMuted == true }
    }

    @Test func aMessageReadAtOnceIsQuietWhenItsBellComesLate() async throws {
        let fake = FakeBurrow()
        let (app, _, place) = try await app(.ready(fake.burrow))
        let running = Task { await app.run() }
        defer { running.cancel() }
        let friend = try #require(fake.burrow.friends.directory.friends.first { !$0.isMuted })
        try await eventually { place.pocket.all().first?.friends.contains { $0.id == friend.id } == true && place.secrets.reader(of: TestWorld.player.id) != nil }
        let read = fake.receive(.text("Ready?"), from: friend.id)
        try await fake.burrow.conversations.markRead(in: read.id.scope)
        #expect(fake.burrow.conversations.list.summaries[read.id.scope]?.unread == 0)
        try await Task.sleep(for: .milliseconds(600))
        guard case .note(let note) = BellDesk(place).open(try #require(fake.bell(for: read))) else { Issue.record("not shown"); return }
        #expect(note.isRepeat && note.isQuiet)
    }

    @Test func aPlayerWithoutAnIdentityLeavesTheExtensionNothing() async throws {
        let (app, device, place) = try await app(FakeBurrow.open(needsSetup: true))
        let player = TestWorld.player.id
        try place.pocket.open(player)
        try place.pocket.keep(PocketPage(player: player, name: "Mia", friends: [], groups: [], off: []))
        try place.secrets.keep(try await FakeBurrow().burrow.network.bellReader(), of: player)
        await device.notifier.badge(3)
        let running = Task { await app.run() }
        defer { running.cancel() }
        try await eventually { await device.notifier.badge == 0 }
        #expect(place.pocket.all().isEmpty && place.secrets.reader(of: player) == nil)
    }

    @Test func comingBackSettlesTheBadgeWithoutANewMessage() async throws {
        let fake = FakeBurrow()
        let (app, device, _) = try await app(.ready(fake.burrow))
        let running = Task { await app.run() }
        defer { running.cancel() }
        let unread = fake.burrow.conversations.list.unreadTotal
        try await eventually { await device.notifier.badge == unread }
        await device.notifier.badge(unread + 1)
        await app.notices.settleBadge()
        #expect(await device.notifier.badge == unread)
    }

    private func app(_ burrow: Opened) async throws -> (AppModel, FakeDevice, BellPlace) {
        let place = BellPlace(pocket: BellPocket(folder: FileManager.default.temporaryDirectory.appending(path: "bell-\(UUID().uuidString)")), secrets: MemoryBellSecrets())
        let device = try await FakeScenario.preview(deviceClass: .iPhone).device
        let app = AppModel(services: TestWorld.services(on: device, burrow: burrow, bell: place))
        app.notices.settle = .milliseconds(300)
        app.notices.wording = { NoticeText(title: "\($0.kind)", body: "") }
        return (app, device, place)
    }
}
