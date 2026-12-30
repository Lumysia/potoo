import BurrowCore
import BurrowFake
import Foundation
import PotooAppModel
import PotooBurrow
import PotooFakes
import PotooInterface
import PotooTestSupport
import PotooTestWorld
import Testing

@Suite(.timeLimit(.minutes(1)))
struct NoticesTests {
    @Test func aChatShowsOneNotificationWithItsNewestMessageUntilItIsRead() async throws {
        let (app, fake, notifier, running) = try await Self.running()
        defer { running.cancel() }
        let friend = try #require(fake.burrow.friends.directory.friends.first { !$0.isMuted }).id
        let thread = "chat-\(friend)"

        fake.receive(.text("Ready for the finals?"), from: friend)
        try await eventually { await notifier.thread(thread)?.body == "Ready for the finals?" }
        fake.receive(.text("Starting in five"), from: friend)
        try await eventually { await notifier.thread(thread)?.body == "Starting in five" }
        let shown = try #require(await notifier.thread(thread))
        #expect(shown.kind == .message)
        #expect(shown.link == AppRoute.chat(PersonRef(friend)).url)
        #expect(await notifier.posted.filter { $0.thread == thread }.count == 1)

        await app.answer(.markRead, link: shown.link, action: nil, overGame: false)
        try await eventually { await notifier.thread(thread) == nil }
    }

    @Test func mutedChatsAndWhatISendMyselfStayQuiet() async throws {
        let (_, fake, notifier, running) = try await Self.running()
        defer { running.cancel() }
        let friends = fake.burrow.friends.directory.friends.filter { !$0.isMuted }.map(\.id)
        let (muted, other) = (try #require(friends.first), try #require(friends.last))
        #expect(muted != other)
        try await fake.burrow.friends.setMuted(true, muted)

        fake.receive(.text("Psst"), from: muted)
        fake.receive(.text("Note to self"), from: fake.me, in: .own)
        fake.receive(.text("Anyone up?"), from: other)
        try await eventually { await notifier.thread("chat-\(other)") != nil }
        #expect(await notifier.posted.map(\.thread) == ["chat-\(other)"])
    }

    @Test func theIconCountsWhatWaitsUntilItIsReadOrMuted() async throws {
        let (app, fake, notifier, running) = try await Self.running()
        defer { running.cancel() }
        let friend = try #require(fake.burrow.friends.directory.friends.first { !$0.isMuted }).id
        let scope = Scope.pair(friend)
        await app.answer(.markRead, link: AppRoute.chat(PersonRef(friend)).url, action: nil, overGame: false)
        let others = app.friendsBadge
        try await eventually { await notifier.badge == others }

        fake.receive(.text("Ready for the finals?"), from: friend)
        fake.receive(.text("Starting in five"), from: friend)
        try await eventually { await notifier.badge == others + 2 }
        try await fake.burrow.friends.setMuted(true, friend)
        try await eventually { await notifier.badge == others }
        try await fake.burrow.friends.setMuted(false, friend)
        try await eventually { await notifier.badge == others + 2 }
        try await fake.burrow.conversations.markRead(in: scope)
        try await eventually { await notifier.badge == others }
    }

    @Test func aPlayerWithoutAnIdentityLeavesNoCountOnTheIcon() async throws {
        let device = try await FakeScenario.preview(deviceClass: .iPhone).device
        await device.notifier.badge(3)
        let app = AppModel(services: TestWorld.services(on: device, burrow: FakeBurrow.open(needsSetup: true)))
        #expect(!app.identity.isOnline)
        let running = Task { await app.run() }
        defer { running.cancel() }
        try await eventually { await device.notifier.badge == 0 }
    }

    @Test func aKindSwitchedOffPostsNothingWhileTheOthersStillDo() async throws {
        let (app, fake, notifier, running) = try await Self.running()
        defer { running.cancel() }
        await app.services.settings.register(NoticeKind.definitions, from: "notifications", for: nil)
        let switches = app.notifications()
        await switches.set(.message, on: false)
        #expect(switches.off == [.message])
        let friend = try #require(fake.burrow.friends.directory.friends.first { !$0.isMuted }).id

        fake.receive(.text("Hello?"), from: friend)
        let stranger = fake.requestFriendship(from: Profile(name: "Quill"))
        try await eventually { await notifier.thread("friend-\(stranger)") != nil }
        #expect(await notifier.thread("chat-\(friend)") == nil)

        await switches.set(.message, on: true)
        #expect(switches.off.isEmpty)
        fake.receive(.text("Hello again"), from: friend)
        try await eventually { await notifier.thread("chat-\(friend)")?.body == "Hello again" }
    }

    @Test func aRequestGoesOnceAnsweredAndOnlyTheirAcceptanceIsNews() async throws {
        let (app, fake, notifier, running) = try await Self.running()
        defer { running.cancel() }
        let asking = fake.requestFriendship(from: Profile(name: "Wren"))
        try await eventually { await notifier.thread("friend-\(asking)")?.kind == .friendRequest }
        let request = try #require(await notifier.thread("friend-\(asking)"))
        #expect(request.body == "Wren")

        await app.answer(.accept, link: request.link, action: nil, overGame: false)
        try await eventually { await notifier.thread("friend-\(asking)") == nil }
        #expect(fake.burrow.friends.directory.person(asking)?.relation == .friend)

        try await fake.burrow.friends.remove(asking)
        let asked = asking
        try await fake.burrow.friends.sendRequest(to: try await fake.burrow.friends.lookUp(code: FakeBurrow.friendCode(of: asked)))
        #expect(fake.burrow.friends.directory.person(asked)?.relation == .requestSent)
        try fake.acceptOutgoingRequest(of: asked)
        try await eventually { await notifier.thread("friend-\(asked)")?.kind == .friendAccepted }
        #expect(await notifier.thread("friend-\(asked)")?.body == "Wren")
    }

    @Test func anInvitationCanBeJoinedFromItsNotification() async throws {
        let (_, fake, notifier, running) = try await Self.running()
        defer { running.cancel() }
        let friend = try #require(fake.burrow.friends.directory.friends.first { !$0.isMuted }).id
        let pass = RoomPass(room: "room-7", ticket: Data([7, 7]), title: FakeSamples.lanternValley.title, gameName: "Lantern Valley", compatibility: RoomCompatibility(gameBuild: "b1"))
        let invite = RoomInvite(pass: pass, expires: Date().addingTimeInterval(600), state: .open(players: 1, capacity: 4))
        fake.receive(.app(AppPayload(kind: KindName(RoomInvite.descriptor.name), version: RoomInvite.descriptor.version, bytes: try invite.encoded())), from: friend)

        let thread = "invitations-chat-\(friend)"
        try await eventually { await notifier.thread(thread) != nil }
        let shown = try #require(await notifier.thread(thread))
        #expect(shown.kind == .invitation)
        #expect(shown.body == "Lantern Valley")
        #expect(shown.action == AppRoute.join(pass).url)
        #expect(shown.link == AppRoute.chat(PersonRef(friend)).url)
    }

    @Test func aReplyIsSentToTheChatAndReadsIt() async throws {
        let (app, fake, notifier, running) = try await Self.running()
        defer { running.cancel() }
        let friend = try #require(fake.burrow.friends.directory.friends.first { !$0.isMuted }).id
        fake.receive(.text("Rematch?"), from: friend)
        try await eventually { await notifier.thread("chat-\(friend)") != nil }

        await app.answer(.reply("  Sure, five minutes "), link: AppRoute.chat(PersonRef(friend)).url, action: nil, overGame: false)
        #expect(try await fake.burrow.conversations.search("Sure, five minutes", in: .pair(friend)).map(\.content) == [.text("Sure, five minutes")])
        try await eventually { await notifier.thread("chat-\(friend)") == nil }
        #expect(fake.burrow.conversations.list.summaries[.pair(friend)]?.unread == 0)
    }

    @Test func aMessageLeftOnTheDeviceIsToldOnceAndNotWhileTheAppIsInFront() async throws {
        let (app, fake, notifier, running) = try await Self.running()
        defer { running.cancel() }
        let friend = try #require(fake.burrow.friends.directory.friends.first { !$0.isMuted }).id
        await app.handingOver.leave()
        #expect(await notifier.thread("not-sent") == nil)

        await app.handingOver.comeBack()
        _ = try await fake.burrow.conversations.send(Draft(.text("See you there")), to: .pair(friend))
        await app.handingOver.finish()
        #expect(await notifier.thread("not-sent") == nil)

        await app.handingOver.leave()
        #expect(await notifier.thread("not-sent")?.link == AppRoute.chat(PersonRef(friend)).url)
        await app.handingOver.comeBack()
        #expect(await notifier.thread("not-sent") == nil)
        await app.handingOver.leave()
        #expect(await notifier.thread("not-sent") == nil)
    }

    @Test func aReplyThatStartedTheAppIsToldWhenItStaysOnTheDevice() async throws {
        let device = try await FakeScenario.preview(deviceClass: .iPhone).device
        let fake = FakeBurrow()
        let app = AppModel(services: TestWorld.services(on: device, burrow: .ready(fake.burrow)))
        app.notices.wording = Self.wording
        let friend = try #require(fake.burrow.friends.directory.friends.first { !$0.isMuted }).id
        let link = AppRoute.chat(PersonRef(friend)).url

        _ = await device.notifier.askPermission()
        await app.answer(.reply("On my way"), link: link, action: nil, overGame: false)
        await app.handingOver.finish()
        #expect(await device.notifier.thread("not-sent")?.link == link)
        await app.handingOver.finish()
        #expect(await device.notifier.thread("not-sent")?.link == link)
    }

    @Test func theSwitchesShowWhatThePlayerAnsweredWhenAsked() async throws {
        let device = try await FakeScenario.preview(deviceClass: .iPhone).device
        await device.notifier.willAnswer(.denied)
        let model = AppModel(services: TestWorld.services(on: device)).notifications()
        await model.reload()
        #expect(model.permission == .undecided)
        await model.askPermission()
        #expect(model.permission == .denied)
    }

    @Test func aGroupChatLinkOpensThatChat() async throws {
        let (app, fake, _, running) = try await Self.running()
        defer { running.cancel() }
        let chat = try #require(fake.burrow.conversations.list.items.first { if case .group = $0.id { true } else { false } })
        guard case .group(let group) = chat.id else { return }
        app.open(try AppRoute(url: AppRoute.groupChat(GroupRef(group)).url))
        #expect(app.section == .friends)
        #expect(app.friendsDestination == .chat(.group(group)))
    }

    @Test func aGameWhoseUpdateCouldNotBePreparedSaysSo() async throws {
        let scenario = try await FakeScenario.preview(deviceClass: .iPhone)
        let app = AppModel(services: TestWorld.services(on: scenario.device))
        let notifier = scenario.device.notifier
        app.notices.settle = .zero
        app.notices.wording = Self.wording
        let running = Task { await app.run() }
        defer { running.cancel() }
        try await eventually { await notifier.permission() == .allowed }
        await app.library.reload()
        let installed = try #require(app.library.games.first { $0.isInstalled }?.id)

        await scenario.host.moveEngine(to: "engine-2")
        try await scenario.host.publish(to: [FakeScenario.player])
        try await eventually { await notifier.thread("game-\(installed.rawValue)")?.body == "update" }
        await scenario.host.hold(false)
        await scenario.host.fail(at: "shaders", .buildFailed)
        _ = await app.library.install(installed)
        try await eventually { await notifier.thread("game-\(installed.rawValue)")?.body == "failed" }
        #expect(await notifier.thread("game-\(installed.rawValue)")?.link == AppRoute.game(installed).url)
    }

    @Test func overARunningGameANotificationOpensTheInGamePanelAtItsChat() async throws {
        let device = try await FakeScenario.standard().device
        let app = AppModel(services: TestWorld.services(on: device))
        let running = Task { await app.run() }
        defer { running.cancel() }
        let friend = try #require(app.identity.burrow?.friends.directory.friends.first).id
        _ = try await device.sessions.start(LaunchRequest(title: FakeSamples.lanternValley.title), decisions: FakeLaunchDecisions())
        try await eventually { app.play.now?.isRunning == true }

        await app.answer(.open, link: AppRoute.chat(PersonRef(friend)).url, action: nil, overGame: true)
        #expect(app.play.overlay?.path == [.friends, .chat(.pair(friend))])
        #expect(app.friendsDestination == nil)
    }

    static func running() async throws -> (AppModel, FakeBurrow, FakeNotifier, Task<Void, Never>) {
        let fake = FakeBurrow()
        let device = try await FakeScenario.preview(deviceClass: .iPhone).device
        let app = AppModel(services: TestWorld.services(on: device, burrow: .ready(fake.burrow)))
        app.notices.settle = .zero
        app.notices.wording = wording
        let running = Task { await app.run() }
        try await eventually { await device.notifier.permission() != .undecided }
        return (app, fake, device.notifier, running)
    }

    static let wording: NoticeWording = { notice in
        let body = switch notice {
        case .unsent: ""
        case .message(let message, _, _): if case .text(let text) = message.content { text } else { "" }
        case .call(_, _, let isMissed): isMissed ? "missed" : "calling"
        case .invitation(let pass, _, _, _): pass.gameName
        case .friendRequest(let name), .friendAccepted(let name): name.ofOther ?? ""
        case .roomLine(let line, _): if case .text(let text) = line.body { text } else { "" }
        case .game(_, let change): "\(change)"
        case .comment(let comment, _, let isReply): (isReply ? "reply: " : "") + comment.text
        case .groupAdded(let group, _): group
        case .deviceRequest(let name): name
        case .roomRequest(let game): game
        case .security(let notice): "\(notice)"
        }
        return NoticeText(title: notice.kind.rawValue, body: body)
    }
}
