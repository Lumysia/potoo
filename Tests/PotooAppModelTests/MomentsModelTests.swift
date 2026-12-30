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
struct MomentsModelTests {
    private let files = TemporaryFolder("drafts")

    @Test func likingAndPostingShowInTheFeed() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let model = app.moments(on: try #require(app.identity.burrow))
        try await eventually { !model.moments.isEmpty }
        let first = try #require(model.moments.first)
        #expect(!model.isLiked(first))
        await model.toggleLike(first)
        try await eventually { model.moments.first.map(model.isLiked) == true }

        #expect(await model.post("  Anyone up for a race tonight?  ", media: MediaSelection(limit: MediaLimits.momentItems)))
        try await eventually { model.moments.contains { $0.text == "Anyone up for a race tonight?" } }
        #expect(!(await model.post("   ", media: MediaSelection(limit: MediaLimits.momentItems))))
    }

    @Test func aGameRidesWithAPostAndNamesWhoElsePlayed() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let burrow = try #require(app.identity.burrow)
        let model = app.moments(on: burrow)
        let me = PersonRef(burrow.identity.me)
        let friend = try #require(burrow.friends.directory.friends.first).id
        let game = MomentGame(title: "0100aaaa00010000", gameName: "Lantern Valley", players: [me, PersonRef(friend)], played: .seconds(5400), ended: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(model.canSend(text: "", media: MediaSelection(limit: MediaLimits.momentItems), game: game))
        #expect(await model.post("", media: MediaSelection(limit: MediaLimits.momentItems), game: game))
        try await eventually { model.moments.contains { model.game(of: $0) != nil } }
        let posted = try #require(model.moments.first { model.game(of: $0) != nil })
        #expect(model.game(of: posted) == game)
        #expect(model.players(of: game, postedBy: burrow.identity.me) == [friend])
        #expect(model.players(of: game, postedBy: friend) == [burrow.identity.me])
        #expect(model.moments.filter { model.game(of: $0) == nil }.allSatisfy { $0.payload == nil })
    }

    @Test func playedGamesAreTheNewestPlayedSessionPerGame() async throws {
        let services = try await TestWorld.services(.preview, deviceClass: .iPhone)
        let app = AppModel(services: services)
        let model = app.moments(on: try #require(app.identity.burrow))
        let items = try await services.library.items().prefix(2).map(\.entry)
        try #require(items.count == 2)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func record(_ id: String, _ title: TitleID, hoursAgo: Double, minutes: Double, with people: Set<PersonRef>? = nil) -> PlayRecord {
            let from = start.addingTimeInterval(-hoursAgo * 3600)
            return PlayRecord(session: SessionID(id), title: title, device: "phone", gameBuild: "build", started: from, playable: minutes > 0 ? from : nil, ended: from.addingTimeInterval(minutes * 60), outcome: .exited, playedWith: people)
        }
        _ = try await services.sessions.importRecords([
            record("old", items[0].title, hoursAgo: 30, minutes: 20),
            record("newest", items[0].title, hoursAgo: 2, minutes: 45, with: ["juno"]),
            record("other", items[1].title, hoursAgo: 5, minutes: 10),
            record("failed", items[1].title, hoursAgo: 1, minutes: 0),
        ])
        let games = await model.playedGames()
        let mine = games.filter { [items[0].title, items[1].title].contains($0.title) }
        #expect(mine.map(\.title) == [items[0].title, items[1].title])
        #expect(mine.first?.players == ["juno"])
        #expect(mine.first?.played == .seconds(45 * 60))
        #expect(mine.first?.gameName == items[0].name.resolved())
    }

    @Test func searchMatchesTextAndAuthorInFeedOrder() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let model = app.moments(on: try #require(app.identity.burrow))
        try await eventually { !model.moments.isEmpty }
        let first = try #require(model.moments.first)
        let author = try #require(model.person(first.author))
        model.searchText = "  \(author.displayName.uppercased()) "
        #expect(model.shown.contains { $0.id == first.id })
        model.searchText = "  sundial "
        #expect(model.shown.isEmpty)
        #expect(await model.post("New Sundial", media: MediaSelection(limit: MediaLimits.momentItems)))
        try await eventually { model.shown.map(\.text) == ["New Sundial"] }
        model.searchText = " \n"
        #expect(model.shown.map(\.id) == model.moments.map(\.id))

        let game = MomentGame(title: "0100aaaa00010000", gameName: "Quartz Harbor", players: [], played: .seconds(60), ended: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(await model.post("", media: MediaSelection(limit: MediaLimits.momentItems), game: game))
        model.searchText = "quartz"
        try await eventually { model.shown.map { model.game(of: $0) } == [game] }
    }

    @Test func aPersonsPostsAreTheirsAloneInFeedOrder() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let model = app.moments(on: try #require(app.identity.burrow))
        try await eventually { !model.moments.isEmpty }
        let author = try #require(model.moments.first { !model.isMine($0.author) }?.author)
        let theirs = model.posts(by: author)
        #expect(!theirs.isEmpty)
        #expect(theirs.allSatisfy { $0.author == author })
        #expect(theirs.map(\.id) == model.moments.filter { $0.author == author }.map(\.id))
        #expect(await model.post("Lantern run", media: MediaSelection(limit: MediaLimits.momentItems)))
        let me = model.burrow.identity.me
        try await eventually { model.posts(by: me).first?.text == "Lantern run" }
        #expect(model.posts(by: author).map(\.id) == theirs.map(\.id))
    }

    @Test func aMomentOfOnlyPhotosPostsAndTheirFilesAreLetGo() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let model = app.moments(on: try #require(app.identity.burrow))
        var selection = MediaSelection(limit: MediaLimits.momentItems)
        let first = try Self.draft("one.jpg", "image/jpeg", in: files)
        let second = try Self.draft("two.mov", "video/quicktime", in: files)
        #expect(selection.add([first, second]).isEmpty)
        #expect(model.canSend(text: "  ", media: selection))

        #expect(await model.post("", media: selection))
        try await eventually { model.moments.contains { $0.text.isEmpty && $0.attachments.count == 2 } }
        let posted = try #require(model.moments.first { $0.text.isEmpty })
        #expect(posted.attachments.map(\.mediaType) == ["image/jpeg", "video/quicktime"])
        #expect(posted.attachments.first?.thumbnail == first.preview)
        #expect(!FileManager.default.fileExists(atPath: first.url.path) && !FileManager.default.fileExists(atPath: second.url.path))
    }

    @Test func aCommentWithAPhotoAndAReplyShowWhoAnsweredWhom() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let model = app.moments(on: try #require(app.identity.burrow))
        try await eventually { !model.moments.isEmpty }
        let moment = try #require(model.moments.first)

        var photo = MediaSelection(limit: MediaLimits.commentItems)
        _ = photo.add([try Self.draft("view.jpg", "image/jpeg", in: files)])
        #expect(await model.comment("", media: photo, on: moment))
        try await eventually { model.moments.first { $0.id == moment.id }?.comments.count == 1 }
        let question = try #require(model.moments.first { $0.id == moment.id }?.comments.first)
        #expect(question.text.isEmpty && question.attachments.map(\.name) == ["view.jpg"] && question.replyTo == nil)

        #expect(await model.comment("Gorgeous", media: MediaSelection(limit: MediaLimits.commentItems), on: moment, replyingTo: question))
        try await eventually { model.moments.first { $0.id == moment.id }?.comments.count == 2 }
        let current = try #require(model.moments.first { $0.id == moment.id })
        let answer = try #require(current.comments.last)
        #expect(answer.replyTo == question.id && model.repliedTo(answer, in: current) == question.author)
        #expect(!(await model.comment("  ", media: MediaSelection(limit: MediaLimits.commentItems), on: moment)))
    }

    @Test func aCommentCanBeWithdrawnByItsAuthorAndTheMomentsAuthor() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let model = app.moments(on: try #require(app.identity.burrow))
        try await eventually { !model.moments.isEmpty }
        let moment = try #require(model.moments.first)
        #expect(await model.comment("Oops", media: MediaSelection(limit: MediaLimits.commentItems), on: moment))
        try await eventually { model.moments.first { $0.id == moment.id }?.comments.contains { $0.text == "Oops" } == true }
        let current = try #require(model.moments.first { $0.id == moment.id })
        let comment = try #require(current.comments.first { $0.text == "Oops" })
        #expect(model.canDelete(comment, in: current))
        await model.delete(comment, in: current)
        try await eventually { model.moments.first { $0.id == moment.id }?.comments.contains { $0.text == "Oops" } == false }
    }

    @Test func aMomentShowsItsNewestCommentsUntilExpanded() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let model = app.moments(on: try #require(app.identity.burrow))
        try await eventually { !model.moments.isEmpty }
        let moment = try #require(model.moments.first)
        for number in 1...5 { #expect(await model.comment("Comment \(number)", media: MediaSelection(limit: 1), on: moment)) }
        try await eventually { model.moments.first { $0.id == moment.id }?.comments.count == 5 }
        let current = try #require(model.moments.first { $0.id == moment.id })
        #expect(model.previewComments(of: current).map(\.text) == ["Comment 4", "Comment 5"])
        #expect(model.hiddenCommentCount(of: current) == 3)
    }

    @Test func likesNameYouFirstThenFriendsByNameAndCountTheRest() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let model = app.moments(on: try #require(app.identity.burrow))
        try await eventually { !model.moments.isEmpty }
        let friends = model.burrow.friends.directory.friends.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        try #require(friends.count >= 3)
        let me = model.burrow.identity.me
        let moment = try #require(model.moments.first)
        let liked = Moment(id: moment.id, author: moment.author, postedAt: moment.postedAt, text: moment.text, likes: Set(friends.prefix(3).map(\.id)).union([me]))
        #expect(model.likers(of: liked) == MomentLikers(named: [me, friends[0].id], others: 2))
        let unliked = Moment(id: moment.id, author: moment.author, postedAt: moment.postedAt, text: moment.text, likes: [friends[2].id, friends[1].id])
        #expect(model.likers(of: unliked) == MomentLikers(named: [friends[1].id, friends[2].id], others: 0))
    }

    @Test func theOwnerSeesWhoCanSeeAMomentAndOthersSeeNothing() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let model = app.moments(on: try #require(app.identity.burrow))
        try await eventually { !model.moments.isEmpty }
        #expect(model.moments.allSatisfy { model.share(of: $0) == nil })
        #expect(await model.post("Hello everyone", media: MediaSelection(limit: 1)))
        try await eventually { model.moments.contains { $0.text == "Hello everyone" } }
        #expect(model.share(of: try #require(model.moments.first { $0.text == "Hello everyone" })) == .allFriends)
    }

    @Test func aHostThatMarksItselfIsNotInTheAudienceOfAMoment() async throws {
        let fake = FakeBurrow()
        let app = AppModel(services: TestWorld.services(on: try await FakeScenario.preview(deviceClass: .iPhone).device, burrow: .ready(fake.burrow)))
        let host = fake.requestFriendship(from: HostProfile.marked(Profile(name: "Studio Mac")))
        try await fake.burrow.friends.accept(host)
        let model = app.moments(on: fake.burrow)
        #expect(await model.post("Hello hosts", media: MediaSelection(limit: 1)))
        try await eventually { model.moments.contains { $0.text == "Hello hosts" } }
        let moment = try #require(model.moments.first { $0.text == "Hello hosts" })
        guard case .friends(let audience)? = moment.audience else {
            Issue.record("Expected a moment for friends, got \(String(describing: moment.audience))")
            return
        }
        #expect(!audience.contains(host))
        #expect(audience == Set(fake.burrow.friends.directory.friends.map(\.id)).subtracting([host]))
        #expect(model.share(of: moment) == .allFriends)
    }

    @Test func aFriendAddedAfterAPostIsGivenItAndAHostIsNot() async throws {
        let fake = FakeBurrow()
        let app = AppModel(services: TestWorld.services(on: try await FakeScenario.preview(deviceClass: .iPhone).device, burrow: .ready(fake.burrow)))
        let model = app.moments(on: fake.burrow)
        #expect(await model.post("Before you came", media: MediaSelection(limit: 1)))
        let early = fake.requestFriendship(from: Profile(name: "Early"))
        try await fake.burrow.friends.accept(early)

        let running = Task { await app.run() }
        defer { running.cancel() }
        try await eventually { Self.readers(of: "Before you came", in: model)?.contains(early) == true }

        let host = fake.requestFriendship(from: HostProfile.marked(Profile(name: "Studio Mac")))
        try await fake.burrow.friends.accept(host)
        let late = fake.requestFriendship(from: Profile(name: "Late"))
        try await fake.burrow.friends.accept(late)
        try await eventually { Self.readers(of: "Before you came", in: model)?.contains(late) == true }
        #expect(Self.readers(of: "Before you came", in: model) == Set(fake.burrow.friends.directory.friends.map(\.id)).subtracting([host]))
    }

    @Test func aPostForSomeFriendsIsNotGivenToTheOthersNorToFriendsAddedLater() async throws {
        let fake = FakeBurrow()
        let app = AppModel(services: TestWorld.services(on: try await FakeScenario.preview(deviceClass: .iPhone).device, burrow: .ready(fake.burrow)))
        let model = app.moments(on: fake.burrow)
        let friends = fake.burrow.friends.directory.friends.map(\.id)
        let media = MediaSelection(limit: 1)
        for device in fake.burrow.identity.devices.all where !device.isThisDevice { try await fake.burrow.identity.removeDevice(device.id) }
        #expect(await model.post("All but one", media: media, to: .allExcept([friends[0]])))
        #expect(await model.post("Just you", media: media, to: .only([friends[1]])))
        #expect(await model.post("Everyone", media: media))
        #expect(!(await model.post("Nobody", media: media, to: .only([]))))
        _ = try await fake.burrow.moments.post("Without a note", attachments: [], to: .friends(Set(friends)))

        let running = Task { await app.run() }
        defer { running.cancel() }
        let late = fake.requestFriendship(from: Profile(name: "Late"))
        try await fake.burrow.friends.accept(late)
        let everyone = Set(friends + [late])
        try await eventually {
            Self.readers(of: "All but one", in: model) == everyone.subtracting([friends[0]])
                && Self.readers(of: "Everyone", in: model) == everyone
                && Self.readers(of: "Without a note", in: model) == everyone
        }
        #expect(Self.readers(of: "Just you", in: model) == [friends[1]])
        let shares = try ["All but one", "Just you", "Everyone"].map { text in model.share(of: try #require(model.moments.first { $0.text == text })) }
        #expect(shares == [.friendsExcept(1), .friends(1), .allFriends])
        let limited = try #require(model.moments.first { $0.text == "All but one" })
        #expect(model.leftOut(of: limited) == [friends[0]])
        #expect(Set(model.people(for: limited)) == everyone.subtracting([friends[0]]))
    }

    @Test func aPostCanBeForOneGroup() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let burrow = try #require(app.identity.burrow)
        let model = app.moments(on: burrow)
        let friend = try #require(burrow.friends.directory.friends.first).id
        let group = try await burrow.groups.create(name: "Lobby", members: [GroupMember(person: friend, role: .member)])
        #expect(await model.post("For the lobby", media: MediaSelection(limit: 1), to: .group(group)))
        try await eventually { model.moments.contains { $0.text == "For the lobby" } }
        let post = try #require(model.moments.first { $0.text == "For the lobby" })
        #expect(post.audience == .group(group) && model.share(of: post) == .group("Lobby"))
        #expect(model.people(for: post) == [friend])
    }

    @Test func otherDevicesThatDontKnowLimitedPostsAreNamed() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let burrow = try #require(app.identity.burrow)
        let model = app.moments(on: burrow)
        #expect(model.devicesWithoutLimits == nil && !model.canLimitPosts)
        await model.checkDevices()
        #expect(model.devicesWithoutLimits?.map(\.id) == burrow.identity.devices.all.filter { !$0.isThisDevice }.map(\.id))
        #expect(!model.canLimitPosts)
        let friend = try #require(burrow.friends.directory.friends.first).id
        #expect(!(await model.post("Just you", media: MediaSelection(limit: 1), to: .only([friend]))))
        #expect(model.failure == .appNeedsUpdate)
        #expect(!model.moments.contains { $0.text == "Just you" })
    }

    private static func readers(of text: String, in model: MomentsModel) -> Set<PersonID>? {
        guard case .friends(let people)? = model.moments.first(where: { $0.text == text })?.audience else { return nil }
        return people
    }

    @Test func aSelectionTakesWhatFitsAndSaysWhatDidNot() throws {
        var selection = MediaSelection(limit: 2)
        let big = MediaDraft(url: URL(fileURLWithPath: "/tmp/big.mov"), name: "big.mov", mediaType: "video/quicktime", preview: Data(), bytes: MediaLimits.fileBytes + 1)
        let drafts = try (1...3).map { try Self.draft("p\($0).jpg", "image/jpeg", in: files) }
        let problems = selection.add([big] + drafts)
        #expect(problems == [.tooBig(name: "big.mov", limit: MediaLimits.fileBytes), .tooMany(limit: 2)])
        #expect(selection.items.map(\.name) == ["p1.jpg", "p2.jpg"] && selection.remaining == 0)
        selection.remove(drafts[0].id)
        #expect(selection.items.map(\.name) == ["p2.jpg"] && selection.remaining == 1)
        for draft in drafts { try? FileManager.default.removeItem(at: draft.url) }
    }

    @Test func aMediaFileIsFetchedOnceIntoTheMomentsFolderAndOldOnesArePruned() async throws {
        let fake = FakeBurrow()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("moments-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        fake.fileRoots[AppFolder.attachments.rawValue] = folder
        let source = try Self.draft("beach.png", "image/png", in: files)
        let ref = try await fake.burrow.files.add(.copy(source.url), readers: .messageReaders)
        let attachment = Attachment(file: ref, name: "beach.png", mediaType: "image/png", thumbnail: source.preview)

        let store = AttachmentStore(files: fake.burrow.files, folder: folder)
        #expect(store.state(of: attachment) == .idle)
        store.load(attachment)
        try await eventually { if case .ready = store.state(of: attachment) { true } else { false } }
        let url = store.location(of: attachment)
        #expect(url.pathExtension == "png" && FileManager.default.fileExists(atPath: url.path))
        #expect(store.state(of: attachment) == .ready(url))

        AttachmentStore.prune(folder: folder, olderThan: Date().addingTimeInterval(-60))
        #expect(FileManager.default.fileExists(atPath: url.path))
        AttachmentStore.prune(folder: folder, olderThan: Date().addingTimeInterval(60))
        #expect(!FileManager.default.fileExists(atPath: url.path))
        try? FileManager.default.removeItem(at: source.url)
    }

    @Test func aPictureWithASmallerCopyIsSentWithItsOriginalAndBothFilesAreLetGo() async throws {
        let shown = try Self.draft("ridge.heic", "image/heic", in: files)
        let picked = try Self.draft("ridge.png", "image/png", in: files)
        let draft = MediaDraft(url: shown.url, name: shown.name, mediaType: shown.mediaType, preview: shown.preview, bytes: 12, original: .init(url: picked.url, name: picked.name, mediaType: picked.mediaType, bytes: MediaLimits.fileBytes + 1))
        var selection = MediaSelection(limit: 2)
        #expect(selection.add([draft]) == [.tooBig(name: "ridge.heic", limit: MediaLimits.fileBytes)])
        let fitting = MediaDraft(url: shown.url, name: shown.name, mediaType: shown.mediaType, preview: shown.preview, bytes: 12, original: .init(url: picked.url, name: picked.name, mediaType: picked.mediaType, bytes: 20))
        #expect(selection.add([fitting]).isEmpty)
        let sent = try #require(selection.attachmentDrafts.first)
        #expect(sent.source == .copy(shown.url) && sent.name == "ridge.heic" && sent.mediaType == "image/heic")
        #expect(sent.original == AttachmentDraft.Original(source: .copy(picked.url), name: "ridge.png", mediaType: "image/png"))
        selection.discardFiles()
        #expect(!FileManager.default.fileExists(atPath: shown.url.path) && !FileManager.default.fileExists(atPath: picked.url.path))
    }

    @Test func anOriginalIsFetchedOnlyWhenAskedForAndBesideItsShownCopy() async throws {
        let fake = FakeBurrow()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("moments-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        fake.fileRoots[AppFolder.attachments.rawValue] = folder
        let shown = try Self.draft("cove.heic", "image/heic", in: files)
        let picked = try Self.draft("cove.png", "image/png", in: files)
        let attachment = Attachment(
            file: try await fake.burrow.files.add(.copy(shown.url), readers: .messageReaders), name: "cove.heic", mediaType: "image/heic",
            original: AttachmentOriginal(file: try await fake.burrow.files.add(.copy(picked.url), readers: .messageReaders), name: "cove.png", mediaType: "image/png")
        )
        let plain = Attachment(file: attachment.file, name: "cove.heic", mediaType: "image/heic")

        let store = AttachmentStore(files: fake.burrow.files, folder: folder)
        #expect(store.originalState(of: plain) == nil)
        store.load(attachment)
        try await eventually { if case .ready = store.state(of: attachment) { true } else { false } }
        #expect(store.originalState(of: attachment) == .idle)
        #expect(store.bestFile(of: attachment) == store.location(of: attachment))
        store.loadOriginal(attachment)
        try await eventually { if case .ready = store.originalState(of: attachment) { true } else { false } }
        guard case .ready(let original) = store.originalState(of: attachment) else { return }
        #expect(store.bestFile(of: attachment) == original)
        #expect(original.pathExtension == "png" && original != store.location(of: attachment))
        #expect(try Data(contentsOf: original) == Data(contentsOf: picked.url))
        for file in [shown.url, picked.url] { try? FileManager.default.removeItem(at: file) }
    }

    static func draft(_ name: String, _ type: String, in folder: TemporaryFolder) throws -> MediaDraft {
        let url = folder.url.appendingPathComponent("\(UUID())-\(name)")
        try Data("picked \(name)".utf8).write(to: url)
        return MediaDraft(url: url, name: name, mediaType: type, preview: Data([1, 2, 3]), bytes: 12)
    }
}
