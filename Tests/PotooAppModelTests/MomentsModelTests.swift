import BurrowCore
import BurrowFake
import Foundation
import PotooAppModel
import PotooFakes
import PotooInterface
import PotooTestWorld
import Testing

@Suite(.timeLimit(.minutes(1)))
struct MomentsModelTests {
    @Test func likingAndPostingShowInTheFeed() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let model = app.moments(on: try #require(app.identity.burrow))
        try await waitUntil { !model.moments.isEmpty }
        let first = try #require(model.moments.first)
        #expect(!model.isLiked(first))
        await model.toggleLike(first)
        try await waitUntil { model.moments.first.map(model.isLiked) == true }

        #expect(await model.post("  Anyone up for a race tonight?  ", media: MediaSelection(limit: MediaLimits.momentItems)))
        try await waitUntil { model.moments.contains { $0.text == "Anyone up for a race tonight?" } }
        #expect(!(await model.post("   ", media: MediaSelection(limit: MediaLimits.momentItems))))
    }

    @Test func searchMatchesTextAndAuthorInFeedOrder() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let model = app.moments(on: try #require(app.identity.burrow))
        try await waitUntil { !model.moments.isEmpty }
        let first = try #require(model.moments.first)
        let author = try #require(model.person(first.author))
        model.searchText = "  \(author.displayName.uppercased()) "
        #expect(model.shown.contains { $0.id == first.id })
        model.searchText = "  sundial "
        #expect(model.shown.isEmpty)
        #expect(await model.post("New Sundial", media: MediaSelection(limit: MediaLimits.momentItems)))
        try await waitUntil { model.shown.map(\.text) == ["New Sundial"] }
        model.searchText = " \n"
        #expect(model.shown.map(\.id) == model.moments.map(\.id))
    }

    @Test func aMomentOfOnlyPhotosPostsAndTheirFilesAreLetGo() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let model = app.moments(on: try #require(app.identity.burrow))
        var selection = MediaSelection(limit: MediaLimits.momentItems)
        let first = try Self.draft("one.jpg", "image/jpeg")
        let second = try Self.draft("two.mov", "video/quicktime")
        #expect(selection.add([first, second]).isEmpty)
        #expect(model.canSend(text: "  ", media: selection))

        #expect(await model.post("", media: selection))
        try await waitUntil { model.moments.contains { $0.text.isEmpty && $0.attachments.count == 2 } }
        let posted = try #require(model.moments.first { $0.text.isEmpty })
        #expect(posted.attachments.map(\.mediaType) == ["image/jpeg", "video/quicktime"])
        #expect(posted.attachments.first?.thumbnail == first.preview)
        #expect(!FileManager.default.fileExists(atPath: first.url.path) && !FileManager.default.fileExists(atPath: second.url.path))
    }

    @Test func aCommentWithAPhotoAndAReplyShowWhoAnsweredWhom() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let model = app.moments(on: try #require(app.identity.burrow))
        try await waitUntil { !model.moments.isEmpty }
        let moment = try #require(model.moments.first)

        var photo = MediaSelection(limit: MediaLimits.commentItems)
        _ = photo.add([try Self.draft("view.jpg", "image/jpeg")])
        #expect(await model.comment("", media: photo, on: moment))
        try await waitUntil { model.moments.first { $0.id == moment.id }?.comments.count == 1 }
        let question = try #require(model.moments.first { $0.id == moment.id }?.comments.first)
        #expect(question.text.isEmpty && question.attachments.map(\.name) == ["view.jpg"] && question.replyTo == nil)

        #expect(await model.comment("Gorgeous", media: MediaSelection(limit: MediaLimits.commentItems), on: moment, replyingTo: question))
        try await waitUntil { model.moments.first { $0.id == moment.id }?.comments.count == 2 }
        let current = try #require(model.moments.first { $0.id == moment.id })
        let answer = try #require(current.comments.last)
        #expect(answer.replyTo == question.id && model.repliedTo(answer, in: current) == question.author)
        #expect(!(await model.comment("  ", media: MediaSelection(limit: MediaLimits.commentItems), on: moment)))
    }

    @Test func aCommentCanBeWithdrawnByItsAuthorAndTheMomentsAuthor() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let model = app.moments(on: try #require(app.identity.burrow))
        try await waitUntil { !model.moments.isEmpty }
        let moment = try #require(model.moments.first)
        #expect(await model.comment("Oops", media: MediaSelection(limit: MediaLimits.commentItems), on: moment))
        try await waitUntil { model.moments.first { $0.id == moment.id }?.comments.contains { $0.text == "Oops" } == true }
        let current = try #require(model.moments.first { $0.id == moment.id })
        let comment = try #require(current.comments.first { $0.text == "Oops" })
        #expect(model.canDelete(comment, in: current))
        await model.delete(comment, in: current)
        try await waitUntil { model.moments.first { $0.id == moment.id }?.comments.contains { $0.text == "Oops" } == false }
    }

    @Test func aMomentShowsItsNewestCommentsUntilExpanded() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let model = app.moments(on: try #require(app.identity.burrow))
        try await waitUntil { !model.moments.isEmpty }
        let moment = try #require(model.moments.first)
        for number in 1...5 { #expect(await model.comment("Comment \(number)", media: MediaSelection(limit: 1), on: moment)) }
        try await waitUntil { model.moments.first { $0.id == moment.id }?.comments.count == 5 }
        let current = try #require(model.moments.first { $0.id == moment.id })
        #expect(model.previewComments(of: current).map(\.text) == ["Comment 3", "Comment 4", "Comment 5"])
        #expect(model.hiddenCommentCount(of: current) == 2)
    }

    @Test func theOwnerSeesWhoCanSeeAMomentAndOthersSeeNothing() async throws {
        let app = AppModel(services: try await TestWorld.services(.preview, deviceClass: .iPhone))
        let model = app.moments(on: try #require(app.identity.burrow))
        try await waitUntil { !model.moments.isEmpty }
        #expect(model.moments.allSatisfy { model.share(of: $0) == nil })
        #expect(await model.post("Hello everyone", media: MediaSelection(limit: 1)))
        try await waitUntil { model.moments.contains { $0.text == "Hello everyone" } }
        #expect(model.share(of: try #require(model.moments.first { $0.text == "Hello everyone" })) == .allFriends)
    }

    @Test func aSelectionTakesWhatFitsAndSaysWhatDidNot() throws {
        var selection = MediaSelection(limit: 2)
        let big = MediaDraft(url: URL(fileURLWithPath: "/tmp/big.mov"), name: "big.mov", mediaType: "video/quicktime", preview: Data(), bytes: MediaLimits.fileBytes + 1)
        let drafts = try (1...3).map { try Self.draft("p\($0).jpg", "image/jpeg") }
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
        let source = try Self.draft("beach.png", "image/png")
        let ref = try await fake.burrow.files.add(.copy(source.url), readers: .messageReaders)
        let attachment = Attachment(file: ref, name: "beach.png", mediaType: "image/png", thumbnail: source.preview)

        let store = AttachmentStore(burrow: fake.burrow, folder: folder)
        #expect(store.state(of: attachment) == .idle)
        store.load(attachment)
        try await waitUntil { if case .ready = store.state(of: attachment) { true } else { false } }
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
        let shown = try Self.draft("ridge.heic", "image/heic")
        let picked = try Self.draft("ridge.png", "image/png")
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
        let shown = try Self.draft("cove.heic", "image/heic")
        let picked = try Self.draft("cove.png", "image/png")
        let attachment = Attachment(
            file: try await fake.burrow.files.add(.copy(shown.url), readers: .messageReaders), name: "cove.heic", mediaType: "image/heic",
            original: AttachmentOriginal(file: try await fake.burrow.files.add(.copy(picked.url), readers: .messageReaders), name: "cove.png", mediaType: "image/png")
        )
        let plain = Attachment(file: attachment.file, name: "cove.heic", mediaType: "image/heic")

        let store = AttachmentStore(burrow: fake.burrow, folder: folder)
        #expect(store.originalState(of: plain) == nil)
        store.load(attachment)
        try await waitUntil { if case .ready = store.state(of: attachment) { true } else { false } }
        #expect(store.originalState(of: attachment) == .idle)
        store.loadOriginal(attachment)
        try await waitUntil { if case .ready = store.originalState(of: attachment) { true } else { false } }
        guard case .ready(let original) = store.originalState(of: attachment) else { return }
        #expect(original.pathExtension == "png" && original != store.location(of: attachment))
        #expect(try Data(contentsOf: original) == Data(contentsOf: picked.url))
        for file in [shown.url, picked.url] { try? FileManager.default.removeItem(at: file) }
    }

    static func draft(_ name: String, _ type: String) throws -> MediaDraft {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID())-\(name)")
        try Data("picked \(name)".utf8).write(to: url)
        return MediaDraft(url: url, name: name, mediaType: type, preview: Data([1, 2, 3]), bytes: 12)
    }
}
