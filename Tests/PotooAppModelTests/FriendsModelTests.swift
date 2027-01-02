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
struct FriendsModelTests {
    private let files = TemporaryFolder("drafts")

    @Test func friendsAreOneListGroupedByWhatTheyAreDoingWithTheirChat() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let burrow = try #require(app.identity.burrow)
        let model = app.friends(on: burrow)
        try await eventually { !model.sections.isEmpty }
        #expect(model.sections.map(\.status) == [.online, .offline])
        let names = model.sections.flatMap(\.rows).map(\.person.displayName)
        #expect(Set(names) == ["Juno", "Mira", "Tom"])
        #expect(names.count == 3)
        let mira = try #require(model.sections.flatMap(\.rows).first { $0.person.displayName == "Mira" })
        #expect(mira.chat?.unread == 1)
        #expect(model.sections.first?.rows.first?.person.displayName == "Mira")
        #expect(model.otherChats.allSatisfy { chat in
            if case .pair(let person) = chat.id { return !burrow.friends.directory.friends.map(\.id).contains(person) }
            return true
        })
        #expect(model.otherChats.contains { $0.title == .group("Friday Game Night") })
    }

    @Test(arguments: [FriendsDestination.requests, .blocked])
    func aChatLinkReplacesTheSelectedDirectoryPage(_ page: FriendsDestination) async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .mac))
        let friend = try #require(app.identity.burrow?.friends.directory.friends.first)
        let id = PersonRef(friend.id)
        app.friendsDestination = page
        app.open(.friend(id))
        app.open(.chat(id))
        #expect(app.presented == nil)
        #expect(app.section == .friends)
        #expect(app.friendsDestination == .chat(.pair(friend.id)))
    }

    @Test func savedMessagesAreTheChatWithYourselfAndNotAmongTheOtherChats() async throws {
        let fake = FakeBurrow()
        let app = AppModel(services: TestWorld.services(on: try await FakeScenario.preview(deviceClass: .iPhone).device, burrow: .ready(fake.burrow)))
        let burrow = try #require(app.identity.burrow)
        let model = app.friends(on: burrow)
        #expect(model.savedMessages?.last?.content == .text("Ideas for the next tournament bracket"))
        #expect(model.showsSavedMessages(titled: "Saved Messages"))

        _ = try await burrow.conversations.send(Draft(.text("Gate code is 4821")), to: .own)
        try await eventually { model.savedMessages?.last?.content == .text("Gate code is 4821") }
        #expect(model.savedMessages?.id == .own && model.savedMessages?.title == .saved)
        #expect(!model.otherChats.contains { $0.id == .own })

        model.searchText = "zzz"
        #expect(!model.showsSavedMessages(titled: "Saved Messages"))
        model.searchText = "saved"
        #expect(model.showsSavedMessages(titled: "Saved Messages"))
    }

    @Test func aPhotoOrVideoCanBeSentAloneOrWithTextAndItsFileIsLetGo() async throws {
        let fake = FakeBurrow()
        let app = AppModel(services: TestWorld.services(on: try await FakeScenario.preview(deviceClass: .iPhone).device, burrow: .ready(fake.burrow)))
        let burrow = try #require(app.identity.burrow)
        let model = app.friends(on: burrow)
        var selection = MediaSelection(limit: MediaLimits.messageItems)
        let photo = try MomentsModelTests.draft("lake.jpg", "image/jpeg", in: files)
        #expect(selection.add([photo]).isEmpty)
        #expect(!model.canSend(text: " ", media: MediaSelection(limit: 1)))
        #expect(model.canSend(text: " ", media: selection))

        #expect(await model.send("  ", media: selection, to: .own))
        try await eventually { model.savedMessages?.last?.attachments.count == 1 }
        let saved = try #require(model.savedMessages?.last)
        #expect(saved.attachments.first?.name == "lake.jpg" && saved.content == .text(""))
        #expect(!FileManager.default.fileExists(atPath: photo.url.path))

        let friend = try #require(burrow.friends.directory.friends.first).id
        let clip = try MomentsModelTests.draft("run.mov", "video/quicktime", in: files)
        var withText = MediaSelection(limit: 1)
        _ = withText.add([clip])
        #expect(await model.send("Look at this", media: withText, to: .pair(friend)))
        try await eventually { model.sections.flatMap(\.rows).contains { $0.chat?.last?.attachments.first?.name == "run.mov" } }
        #expect(!(await model.send("", media: MediaSelection(limit: 1), to: .own)))
    }

    @Test func searchNarrowsFriendsAndOtherChatsByName() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let model = app.friends(on: try #require(app.identity.burrow))
        try await eventually { !model.sections.isEmpty }
        model.searchText = "mir"
        #expect(model.sections.flatMap(\.rows).map(\.person.displayName) == ["Mira"])
        #expect(model.otherChats.allSatisfy { FriendsModel.name(in: $0.title)?.localizedStandardContains("mir") == true })
        model.searchText = "zzz"
        #expect(!model.hasAnyone)
        #expect(model.requests.map(\.displayName) == ["Kai"])
    }

    @Test func losingTheNetworkShowsTheDeviceOfflineUntilItIsBack() async throws {
        let services = try await TestWorld.services(.preview, deviceClass: .iPhone)
        let device = try #require(services.system.device as? FakeDeviceStatus)
        let app = AppModel(services: services)
        let model = app.friends(on: try #require(app.identity.burrow))
        let running = Task { await app.run() }
        defer { running.cancel() }
        device.setOnline(false)
        try await eventually { model.isOffline }
        device.setOnline(true)
        try await eventually { !model.isOffline }
    }

    @Test func aChatOpensWithItsMessagesAndMarksWhatOthersSaidRead() async throws {
        let fake = FakeBurrow()
        let app = AppModel(services: TestWorld.services(on: try await FakeScenario.preview(deviceClass: .iPhone).device, burrow: .ready(fake.burrow)))
        let burrow = try #require(app.identity.burrow)
        let model = app.friends(on: burrow)
        let friend = try #require(burrow.friends.directory.friends.first).id
        let scope = Scope.pair(friend)
        let theirs = fake.receive(.text("Ready when you are"), from: friend)
        let mine = try await burrow.conversations.send(Draft(.text("On my way")), to: scope)
        #expect(burrow.conversations.list.items.first { $0.id == scope }?.unread == 1)
        #expect(model.unread(in: scope) == 1)
        let waiting = { burrow.conversations.list.unreadTotal + burrow.friends.directory.requests.count }
        #expect(app.friendsBadge == waiting() && waiting() > 0)

        let shown = await model.open(scope)
        #expect(shown.messages.contains { $0.id == theirs.id })
        await model.markRead(in: scope)

        let view = await burrow.conversations.open(scope)
        try await view.loadOlder()
        #expect(view.messages.first { $0.id == theirs.id }?.isRead == true)
        #expect(view.messages.contains { $0.id == mine })
        #expect(burrow.conversations.list.items.first { $0.id == scope }?.unread == 0)
        #expect(model.unread(in: scope) == 0)
        #expect(model.failure == nil)
        #expect(app.friendsBadge == waiting())
    }

    @Test func aChatOnScreenIsKeptReadFromTheListsScopeAsMessagesArriveInIt() async throws {
        let fake = FakeBurrow()
        let app = AppModel(services: TestWorld.services(on: try await FakeScenario.preview(deviceClass: .iPhone).device, burrow: .ready(fake.burrow)))
        let burrow = try #require(app.identity.burrow)
        let model = app.friends(on: burrow)
        let row = try #require(model.sections.flatMap(\.rows).first { $0.chat != nil })
        let friend = row.person.id
        let before = model.unread(in: row.scope)
        let waiting = fake.receive(.text("Ready when you are"), from: friend)
        #expect(model.unread(in: row.scope) == before + 1)

        let shown = await model.open(row.scope)
        let keeping = Task { await model.keepRead(row.scope, isShown: true) }
        defer { keeping.cancel() }
        try await eventually { shown.messages.first { $0.id == waiting.id }?.isRead == true }
        #expect(model.unread(in: row.scope) == 0)

        for text in ["Now?", "Hello?"] {
            let arriving = fake.receive(.text(text), from: friend)
            try await eventually { shown.messages.first { $0.id == arriving.id }?.isRead == true }
            #expect(model.unread(in: row.scope) == 0)
        }
        #expect(model.failure == nil)
    }

    @Test func aChatThatIsNotShownIsLeftUnreadUntilItIs() async throws {
        let fake = FakeBurrow()
        let app = AppModel(services: TestWorld.services(on: try await FakeScenario.preview(deviceClass: .iPhone).device, burrow: .ready(fake.burrow)))
        let burrow = try #require(app.identity.burrow)
        let model = app.friends(on: burrow)
        let friend = try #require(burrow.friends.directory.friends.first).id
        let scope = Scope.pair(friend)
        _ = fake.receive(.text("Ready when you are"), from: friend)

        await model.keepRead(scope, isShown: false)
        #expect(model.unread(in: scope) == 1)

        let keeping = Task { await model.keepRead(scope, isShown: true) }
        defer { keeping.cancel() }
        try await eventually { model.unread(in: scope) == 0 }
    }

    @Test func aGroupOnScreenIsKeptReadWhateverPartOfItIsLoaded() async throws {
        let fake = FakeBurrow()
        let app = AppModel(services: TestWorld.services(on: try await FakeScenario.preview(deviceClass: .iPhone).device, burrow: .ready(fake.burrow)))
        let burrow = try #require(app.identity.burrow)
        let model = app.friends(on: burrow)
        let friend = try #require(burrow.friends.directory.friends.first).id
        let group = try #require(await model.createGroup(named: "Lobby", with: [friend]))
        for number in 1...60 { _ = fake.receive(.text("Message \(number)"), from: friend, in: group) }
        #expect(model.unread(in: group) == 60)

        let shown = await model.open(group)
        let keeping = Task { await model.keepRead(group, isShown: true) }
        defer { keeping.cancel() }
        try await eventually { model.unread(in: group) == 0 }
        let arriving = fake.receive(.text("One more"), from: friend, in: group)
        try await eventually { shown.messages.first { $0.id == arriving.id }?.isRead == true }
        #expect(model.unread(in: group) == 0)
    }

    @Test func savedMessagesOnScreenStayQuiet() async throws {
        let fake = FakeBurrow()
        let app = AppModel(services: TestWorld.services(on: try await FakeScenario.preview(deviceClass: .iPhone).device, burrow: .ready(fake.burrow)))
        let model = app.friends(on: try #require(app.identity.burrow))
        let shown = await model.open(.own)
        let keeping = Task { await model.keepRead(.own, isShown: true) }
        defer { keeping.cancel() }
        _ = try await model.burrow.conversations.send(Draft(.text("A note")), to: .own)
        try await eventually { shown.messages.contains { $0.content == .text("A note") } }
        #expect(model.unread(in: .own) == 0)
        #expect(model.failure == nil)
    }

    @Test func aMistypedFriendCodeIsRefusedBeforeAnyLookup() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let model = app.friends(on: try #require(app.identity.burrow))
        #expect(await model.codeFinder().found(by: "not a code") == nil)
        #expect(model.failure == .invalid)
    }
}

extension FriendsModelTests {
    @Test func aGroupIsMadeOfPickedFriendsAndOpensItsChat() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let burrow = try #require(app.identity.burrow)
        let model = app.friends(on: burrow)
        let picked = Set(model.groupCandidates.prefix(2).map(\.id))
        #expect(await model.createGroup(named: "  ", with: picked) == nil)
        #expect(await model.createGroup(named: "Lobby", with: []) == nil)
        let scope = try #require(await model.createGroup(named: " Lobby ", with: picked))
        guard case .group(let id) = scope else { Issue.record("not a group"); return }
        let group = try #require(burrow.friends.directory.groups[id])
        #expect(group.name == "Lobby")
        #expect(Set(group.members.map(\.person)).isSuperset(of: picked))
        #expect(model.otherChats.contains { $0.id == scope })
        #expect(model.failure == nil)
    }

    @Test func peopleLeftOutAreMissingFromThePickersSections() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let model = app.friends(on: try #require(app.identity.burrow))
        let mira = try #require(model.people.first { $0.displayName == "Mira" })
        let everyone = Set(model.people.map(\.id))
        #expect(model.sections(without: []) == model.sections)
        #expect(Set(model.sections(without: [mira.id]).flatMap(\.rows).map(\.id)) == everyone.subtracting([mira.id]))
        #expect(model.sections(without: everyone).isEmpty)
    }

    @Test func aNicknamedFriendIsAlsoFoundByTheirOwnName() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let burrow = try #require(app.identity.burrow)
        let model = app.friends(on: burrow)
        let mira = try #require(model.people.first { $0.displayName == "Mira" })
        try await burrow.friends.setNickname("Captain", for: mira.id)
        for query in ["capt", "mira"] {
            model.searchText = query
            #expect(model.sections.flatMap(\.rows).map(\.id) == [mira.id])
        }
        model.searchText = "  "
        #expect(!model.isSearching)
    }

    @Test func thePickersGroupsAreTheOnesThePlayerIsStillIn() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let model = app.friends(on: try #require(app.identity.burrow))
        let member = try #require(model.groupCandidates.first)
        let scope = try #require(await model.createGroup(named: "Lobby", with: [member.id]))
        guard case .group(let id) = scope else { Issue.record("not a group"); return }
        #expect(model.groups.contains { $0.id == scope })
        model.searchText = "zzz"
        #expect(model.groups.isEmpty)
        model.searchText = ""
        #expect(await model.leave(id))
        #expect(!model.groups.contains { $0.id == scope })
    }

    @Test func aGroupIsMutedAndLeftFromItsChat() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let burrow = try #require(app.identity.burrow)
        let model = app.friends(on: burrow)
        let member = try #require(model.groupCandidates.first)
        let scope = try #require(await model.createGroup(named: "Lobby", with: [member.id]))
        guard case .group(let id) = scope else { Issue.record("not a group"); return }
        let directory = burrow.friends.directory
        #expect(directory.groups[id]?.myRole == .admin)
        await model.setMuted(true, in: scope)
        #expect(directory.isMuted(scope))
        await model.setMuted(false, in: scope)
        #expect(!directory.isMuted(scope))
        #expect(await model.leave(id))
        #expect(burrow.conversations.list.title(of: scope) == .leftGroup("Lobby"))
        #expect(!directory.myGroups.contains { $0.id == id })
        #expect(model.failure == nil)
    }
}

extension FriendsModelTests {
    @Test func eachChatOffersOnlyTheActionsThatApplyAndEachOneDoesWhatItSays() async throws {
        let fake = FakeBurrow()
        let app = AppModel(services: TestWorld.services(on: try await FakeScenario.preview(deviceClass: .iPhone).device, burrow: .ready(fake.burrow)))
        let burrow = try #require(app.identity.burrow)
        let model = app.friends(on: burrow)
        let friend = try #require(burrow.friends.directory.friends.first).id
        let chat = Scope.pair(friend)
        _ = fake.receive(.text("Rematch?"), from: friend)
        await model.setMuted(false, in: chat)
        #expect(model.actions(for: chat) == [.markRead, .mute, .favorite, .showInfo, .delete, .removeFriend])
        #expect(model.actions(for: .own) == [.delete])

        await model.setMuted(true, in: chat)
        #expect(model.actions(for: chat).contains(.unmute))
        await model.markRead(in: chat)
        await model.delete(chat)
        #expect(model.actions(for: chat) == [.unmute, .favorite, .showInfo, .removeFriend])
        #expect(!burrow.conversations.list.items.contains { $0.id == chat })

        await model.delete(.own)
        #expect(model.savedMessages?.last == nil)
        #expect(model.actions(for: .own).isEmpty)

        let group = try #require(await model.createGroup(named: "Lobby", with: [friend]))
        #expect(model.actions(for: group) == [.mute, .showInfo, .leaveGroup])
        #expect(await model.removeFriend(friend))
        #expect(model.actions(for: chat) == [.showInfo])
        #expect(model.failure == nil)
    }
}

extension FriendsModelTests {
    @Test func aSendThatFailsKeepsThePickedFilesSoTheyCanBeSentAgain() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let burrow = try #require(app.identity.burrow)
        let model = app.friends(on: burrow)
        let friend = try #require(burrow.friends.directory.friends.first)
        try await burrow.friends.setBlocked(true, friend.id)
        let photo = try MomentsModelTests.draft("lake.jpg", "image/jpeg", in: files)
        var selection = MediaSelection(limit: 1)
        _ = selection.add([photo])
        #expect(!(await model.send("Hi", media: selection, to: .pair(friend.id))))
        #expect(model.failure != nil)
        #expect(FileManager.default.fileExists(atPath: photo.url.path))
    }

    @Test func aBuildHostIsNeitherAFriendNorAChatNorUnread() async throws {
        let fake = FakeBurrow()
        try await fake.burrow.data.register(DataKinds.all)
        var services = TestWorld.services(on: try await FakeScenario.preview(deviceClass: .iPhone).device, burrow: .ready(fake.burrow))
        let person = try #require(fake.burrow.friends.directory.friends.first).id
        let world = FakeWorld()
        let host = FakeBuildHost(id: PersonRef(person), name: "Studio Mac", world: world, catalog: FakeSamples.catalog())
        services.buildClient = FakeBuildServiceClient(world: world, person: "player", hosts: [host])
        let app = AppModel(services: services)
        let burrow = try #require(app.identity.burrow)
        let model = app.friends(on: burrow)
        let badge = app.friendsBadge
        #expect(model.people.contains { $0.id == person })
        _ = fake.receive(.app(AppPayload(kind: KindName(HostCatalog.descriptor.name), version: HostCatalog.descriptor.version, bytes: Data())), from: person)
        try await eventually { app.hostPeople.ids.contains(person) }

        #expect(app.hostPeople.ids.contains(person))
        #expect(!model.people.contains { $0.id == person })
        #expect(!model.sections.flatMap(\.rows).contains { $0.person.id == person })
        #expect(!model.otherChats.contains { $0.id == .pair(person) })
        #expect(app.friendsBadge == badge)
    }

    @Test func aHostThatMarksItselfIsNeitherAFriendNorAnAskedForOne() async throws {
        let fake = FakeBurrow(.fresh("Player"))
        let app = AppModel(services: TestWorld.services(on: try await FakeScenario.preview(deviceClass: .iPhone).device, burrow: .ready(fake.burrow)))
        let model = app.friends(on: fake.burrow)
        let host = fake.requestFriendship(from: HostProfile.marked(Profile(name: "Studio Mac")))
        let mira = fake.requestFriendship(from: Profile(name: "Mira"))
        try await fake.burrow.friends.accept(host)
        try await fake.burrow.friends.accept(mira)
        #expect(model.people.map(\.id) == [mira])
        #expect(model.groupCandidates.map(\.id) == [mira])

        let ines = fake.requestFriendship(from: Profile(name: "Ines"))
        try await fake.burrow.friends.accept(ines)
        try await fake.burrow.friends.remove(ines)
        try await fake.burrow.friends.remove(host)
        for person in [host, ines] {
            let introduction = try await fake.burrow.friends.lookUp(code: FakeBurrow.friendCode(of: person))
            try await fake.burrow.friends.sendRequest(to: introduction)
        }
        #expect(model.sentRequests.map(\.id) == [ines])
    }
}

extension FriendsModelTests {
    @Test func aFavoriteFriendIsKeptAtTheTopOnAllOfThePlayersDevices() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let burrow = try #require(app.identity.burrow)
        try await burrow.data.register(DataKinds.all)
        let model = app.friends(on: burrow)
        let following = Task { await model.follow() }
        defer { following.cancel() }
        try await eventually { !model.sections.isEmpty }
        let tom = try #require(model.people.first { $0.displayName == "Tom" }).id

        await model.setFavorite(true, tom)
        #expect(model.sections.first?.status == .favorites)
        #expect(model.sections.first?.rows.map(\.id) == [tom])
        #expect(model.sections.flatMap(\.rows).filter { $0.id == tom }.count == 1)
        #expect(model.actions(for: .pair(tom)).contains(.unfavorite))
        let kind = RecordSet<FavoriteFriend>(FavoriteFriend.self)
        let record = FavoriteFriend(person: PersonRef(tom))
        #expect(try await burrow.data.elements(in: kind) == [record])

        let page = app.profile(of: PersonRef(tom), on: burrow)
        let followingPage = Task { await page.follow() }
        defer { followingPage.cancel() }
        try await eventually { page.isFavorite }
        await page.setFavorite(false)
        try await eventually { model.favorites.isEmpty }
        #expect(try await burrow.data.elements(in: kind).isEmpty)
        #expect(!model.sections.contains { $0.status == .favorites })
        #expect(model.actions(for: .pair(tom)).contains(.favorite))
        #expect(model.failure == nil)
    }
}
