import BurrowCore
import BurrowFake
import Foundation
import PotooAppModel
import PotooFakes
import PotooTestWorld
import PotooInterface
import PotooTestSupport
import Testing

@Suite(.timeLimit(.minutes(1)))
struct MessageActionsTests {
    private func world() async throws -> (FriendsModel, Burrow, Scope) {
        let fake = FakeBurrow()
        let app = AppModel(services: TestWorld.services(on: try await FakeScenario.preview(deviceClass: .iPhone).device, burrow: .ready(fake.burrow)))
        let burrow = try #require(app.identity.burrow)
        let friend = try #require(burrow.friends.directory.friends.first).id
        return (app.friends(on: burrow), burrow, .pair(friend))
    }

    private func sent(_ text: String, in scope: Scope, by model: FriendsModel, replying: MessageID? = nil) async throws -> Message {
        #expect(await model.send(text, media: MediaSelection(limit: 1), to: scope, replying: replying))
        let view = await model.open(scope)
        return try #require(view.messages.last { $0.content == .text(text) })
    }

    @Test func aMessageOffersOnlyWhatBurrowCanDoWithIt() async throws {
        let (model, burrow, scope) = try await world()
        let mine = try await sent("See you at nine", in: scope, by: model)
        let all = MessageActions(mine, me: burrow.identity.me)
        #expect(all.canReply && all.canEdit && all.canUnsend && all.canSave && all.copyText == "See you at nine")

        var theirs: Message?
        for friend in burrow.friends.directory.friends where theirs == nil {
            theirs = await model.open(.pair(friend.id)).messages.first { $0.sender != burrow.identity.me && $0.content != .retracted }
        }
        let incoming = try #require(theirs)
        let others = MessageActions(incoming, me: burrow.identity.me)
        #expect(others.canReply && !others.canEdit && !others.canUnsend)

        let saved = try await sent("Gate code", in: .own, by: model)
        let kept = MessageActions(saved, me: burrow.identity.me)
        #expect(!kept.canSave && kept.canForward)
    }

    @Test func aReplyCarriesTheMessageItAnswers() async throws {
        let (model, _, scope) = try await world()
        let first = try await sent("Tonight?", in: scope, by: model)
        let answer = try await sent("Yes!", in: scope, by: model, replying: first.id)
        #expect(answer.replyTo == first.id)
        #expect(ComposerMode.reply(first).replyTarget == first.id && ComposerMode.message.replyTarget == nil)
    }

    @Test func editingUnsendingAndDeletingChangeTheChat() async throws {
        let (model, burrow, scope) = try await world()
        let message = try await sent("Frist draft", in: scope, by: model)
        #expect(await model.edit(message, to: "First draft"))
        let view = await model.open(scope)
        try await eventually { view.messages.contains { $0.id == message.id && $0.content == .text("First draft") && $0.isEdited } }
        #expect(!(await model.edit(message, to: "  ")))

        await model.unsend(message)
        try await eventually { view.messages.contains { $0.id == message.id && $0.content == .retracted } }
        let gone = try #require(view.messages.first { $0.id == message.id })
        let actions = MessageActions(gone, me: burrow.identity.me)
        #expect(!actions.canReply && !actions.canUnsend && !actions.canEdit && !actions.canSave && !actions.canForward && actions.copyText == nil)

        await model.deleteForMe(gone)
        try await eventually { !view.messages.contains { $0.id == message.id } }
    }

    @Test func forwardingPutsACopyInAnotherChatAndLeavesTheReplyBehind() async throws {
        let (model, burrow, scope) = try await world()
        let first = try await sent("Which room?", in: scope, by: model)
        let answer = try await sent("The blue one", in: scope, by: model, replying: first.id)
        let other = try #require(burrow.friends.directory.friends.map { Scope.pair($0.id) }.first { $0 != scope })
        #expect(await model.forward(answer, to: other))
        let view = await model.open(other)
        try await eventually { view.messages.last?.content == .text("The blue one") }
        #expect(view.messages.last?.replyTo == nil)
    }

    @Test(arguments: [RoomInvite.descriptor.name, WorkshopEntry.descriptor.name], [false, true])
    func anAppsMessageStaysWhereItIs(_ kind: String, hasFile: Bool) async throws {
        let (model, burrow, scope) = try await world()
        var message = try await sent("Stand-in", in: scope, by: model)
        message.content = .app(AppPayload(kind: KindName(kind), version: 1, bytes: Data()))
        let file = FileRef(id: try #require(FileID(burrow.identity.me.description)), size: 1)
        if hasFile { message.attachments = [Attachment(file: file, name: "mod.zip", mediaType: "application/zip")] }
        let actions = MessageActions(message, me: burrow.identity.me)
        #expect(!actions.canForward && !actions.canSave && !actions.hasAttachments)
        #expect(actions.canReply && actions.canUnsend)
        #expect(!(await model.forward(message, to: .own)))
    }

    @Test func savingPutsACopyInSavedMessages() async throws {
        let (model, _, scope) = try await world()
        let message = try await sent("Worth keeping", in: scope, by: model)
        #expect(await model.forward(message, to: .own))
        try await eventually { model.savedMessages?.last?.content == .text("Worth keeping") }
    }

    @MainActor
    private final class Sender: Files {
        let fake: FakeBurrow
        var isAway = false

        init(_ fake: FakeBurrow) { self.fake = fake }

        nonisolated func fetch(_ file: FileRef, to destination: FileLocation, route: FetchRoute) -> any FileFetch {
            Fetch(file: file, progress: AsyncStream { continuation in
                Task {
                    if await self.isAway { continuation.yield(FileProgress(total: file.size, reusedLocally: 0, downloaded: 0, state: .waitingForSource)) }
                    while await self.isAway { try? await Task.sleep(for: .milliseconds(50)) }
                    for await progress in self.fake.fetch(file, to: destination, route: route).progress { continuation.yield(progress) }
                    continuation.finish()
                }
            })
        }

        func add(_ source: FileSource, readers: FileReaders) async throws(BurrowError) -> FileRef { try await fake.add(source, readers: readers) }
        func moved(_ file: FileRef, to location: FileLocation) async -> Bool { await fake.moved(file, to: location) }
        func stopOffering(_ file: FileRef) async { await fake.stopOffering(file) }
        func setStorageLimit(_ bytes: UInt64?) async throws(BurrowError) { try await fake.setStorageLimit(bytes) }
        func keepAttachments(_ keeping: AttachmentKeeping?) async { await fake.keepAttachments(keeping) }
    }

    private struct Fetch: FileFetch {
        let file: FileRef
        let progress: AsyncStream<FileProgress>

        func pause() async {}
        func resume() async {}
        func cancel() async {}
        func allowRelay() async {}
        func feed(from location: FileLocation) async {}
    }

    private struct Album {
        let fake = FakeBurrow()
        let sender: Sender
        let folder = FileManager.default.temporaryDirectory.appending(path: "album-\(UUID())")
        let model: FriendsModel
        let store: AttachmentStore
        let friend: PersonID

        @MainActor
        init() async throws {
            let app = AppModel(services: TestWorld.services(on: try await FakeScenario.preview(deviceClass: .iPhone).device, burrow: .ready(fake.burrow)))
            sender = Sender(fake)
            store = AttachmentStore(files: sender, folder: folder, senderPatience: .milliseconds(400))
            model = FriendsModel(burrow: fake.burrow, services: app.services, attachments: store, playing: app.playing(on: fake.burrow), hosts: app.hostPeople, connection: app.connection)
            friend = try #require(fake.burrow.friends.directory.friends.first).id
            try FileManager.default.createDirectory(at: folder.appending(path: "sent"), withIntermediateDirectories: true)
            fake.fileRoots[AppFolder.attachments.rawValue] = folder
        }

        @MainActor
        func file(_ name: String) async throws -> FileRef {
            let file = folder.appending(path: "sent/\(name)")
            try Data(name.utf8).write(to: file)
            return try await fake.burrow.files.add(.copy(file), readers: .messageReaders)
        }

        @MainActor
        func photo(_ name: String) async throws -> BurrowCore.Attachment {
            let original = AttachmentOriginal(file: try await file("\(name).png"), name: "\(name).png", mediaType: "image/png")
            return BurrowCore.Attachment(file: try await file("\(name).heic"), name: "\(name).heic", mediaType: "image/heic", thumbnail: Data(name.utf8), original: original)
        }

        @MainActor
        func saved() async -> [Message] {
            await fake.burrow.conversations.open(.own).messages
        }
    }

    @Test func savingFetchesEveryPhotoAndOriginalThatIsNotHereYet() async throws {
        let album = try await Album()
        defer { try? FileManager.default.removeItem(at: album.folder) }
        let photos = [try await album.photo("lake"), try await album.photo("ridge")]
        album.store.load(photos[0])
        try await eventually { if case .ready = album.store.state(of: photos[0]) { true } else { false } }
        let before = await album.saved().count

        #expect(await album.model.forward(album.fake.receive(.text(""), from: album.friend, attachments: photos), to: .own))
        #expect(album.model.failure == nil)
        try await eventually { await album.saved().count == before + 1 }
        #expect(await album.saved().last?.attachments == photos)
    }

    @Test func aMessageWhoseFilesStayOutOfReachIsNotSavedInPart() async throws {
        let album = try await Album()
        defer { try? FileManager.default.removeItem(at: album.folder) }
        let photos = [try await album.photo("lake"), try await album.photo("ridge")]
        album.store.load(photos[0])
        try await eventually { if case .ready = album.store.state(of: photos[0]) { true } else { false } }
        let message = album.fake.receive(.text("Both"), from: album.friend, attachments: photos)
        let before = await album.saved().count

        album.sender.isAway = true
        #expect(await !album.model.forward(message, to: .own))
        #expect(album.model.failure == .unreachable)
        #expect(await album.saved().count == before)

        album.model.failure = nil
        album.sender.isAway = false
        for photo in photos {
            try await eventually {
                if case .ready = album.store.state(of: photo), case .ready? = album.store.originalState(of: photo) { true } else { false }
            }
        }
        #expect(await album.model.forward(message, to: .own))
        #expect(album.model.failure == nil)
        #expect(await album.saved().last?.attachments == photos)
    }

    @Test func aFileThatIsGoneStopsTheSaveAndSaysTheSenderIsOutOfReach() async throws {
        let album = try await Album()
        defer { try? FileManager.default.removeItem(at: album.folder) }
        let photo = try await album.photo("lake")
        await album.fake.stopOffering(try #require(photo.original).file)
        let before = await album.saved().count
        #expect(await !album.model.forward(album.fake.receive(.text(""), from: album.friend, attachments: [photo]), to: .own))
        #expect(album.model.failure == .unreachable)
        #expect(await album.saved().count == before)
    }
}
