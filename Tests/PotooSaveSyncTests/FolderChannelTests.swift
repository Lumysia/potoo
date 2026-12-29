import Foundation
import PotooInterface
import PotooTestSupport
import Testing
@testable import PotooSaveSync

@Suite struct FolderChannelTests {
    private let title: TitleID = "0100F00D00010000", ana: PersonRef = "person-1"
    private let disk = TemporaryFolder("disk")

    private func picked(_ name: String) throws -> URL {
        let folder = disk.url.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func channel(_ picked: URL, _ inner: String?, signals: AsyncStream<Void> = AsyncStream { _ in }) -> FolderChannel {
        FolderChannel(files: PlainFiles(), inner: inner, picked: { picked }, signals: { signals })
    }

    private func prepare(_ picked: URL, apart own: [URL] = [], tryOut: (URL) async throws(Reason) -> Void = { _ in }) async throws(Reason) -> String? {
        try await FolderChannel.prepare(picked, files: PlainFiles(), apart: own, tryOut: tryOut)
    }

    private func tree() throws -> [String] { try FileManager.default.subpathsOfDirectory(atPath: disk.url.path).sorted() }

    @Test func devicesMeetWhetherTheyPickedPotoosFolderOrTheOneItIsIn() async throws {
        let outer = try picked("Shared")
        let phone = channel(outer, try await prepare(outer)), inner = outer.appendingPathComponent("Potoo", isDirectory: true)
        let mac = channel(inner, try await prepare(inner))
        #expect(try await phone.folder().path == mac.folder().path)
        #expect(try tree() == ["Shared", "Shared/Potoo", "Shared/Potoo/Saves"])
    }

    @Test(arguments: ["Shared/Potoo", "Shared/Potoo/Saves", "Shared"]) func aFolderThatIsGoneIsNeverOneWithoutSaves(gone: String) async throws {
        let outer = try picked("Shared"), channel = channel(outer, try await prepare(outer)), saves = SyncedSaves(over: channel, of: ana)
        _ = try await saves.place(of: title, people: [.primary: ana], device: ana)
        try FileManager.default.removeItem(at: disk.url.appendingPathComponent(gone))
        let before = try tree()
        #expect(await channel.status() == .unavailable(.saveFolderMissing))
        await #expect(throws: Reason.saveFolderMissing) { try await saves.place(of: title, people: [.primary: ana], device: ana) }
        await #expect(throws: Reason.saveFolderMissing) { try await saves.lineage(of: title, owner: .person(ana), as: .player(.primary)) }
        await #expect(throws: Reason.saveFolderMissing) { try await saves.append(SaveLineageEntry(id: "a", title: title, part: .player(.primary), digest: "d", parents: [], device: "phone", gameBuild: nil, at: Date(), origin: .played), owner: .person(ana), by: "phone") }
        #expect(try tree() == before)
    }

    @Test(arguments: [false, true]) func aGameThatRunsNeverBringsBackAFolderThatIsGone(isMoved: Bool) async throws {
        let outer = try picked("Shared"), channel = channel(outer, try await prepare(outer)), saves = SyncedSaves(over: channel, of: ana)
        let game = try #require(try await saves.place(of: title, people: [.primary: ana], device: ana).saves[.player(.primary)]).game
        let root = outer.appendingPathComponent("Potoo")
        if isMoved { try FileManager.default.moveItem(at: root, to: disk.url.appendingPathComponent("Elsewhere")) } else { try FileManager.default.removeItem(at: root) }
        let before = try tree(), entry = SaveLineageEntry(id: "a", title: title, part: .player(.primary), digest: "d", parents: [], device: "phone", gameBuild: nil, at: Date(), origin: .played)
        await #expect(throws: Reason.self) { try await HistoryWriter(PlainFiles()).append(entry, owner: .person(ana), by: "phone", in: game) }
        #expect(try tree() == before)
        #expect(await channel.status() == .unavailable(.saveFolderMissing))
    }

    @Test func aFolderThatHoldsWhatPotooKeepsElsewhereIsRefused() async throws {
        let outer = try picked("Shared"), games = try picked("Shared/Potoo/Games"), app = try picked("App")
        await #expect(throws: Reason.saveFolderInUse) { try await prepare(outer, apart: [games]) }
        await #expect(throws: Reason.saveFolderInUse) { try await prepare(app, apart: [app]) }
        #expect(try tree() == ["App", "Shared", "Shared/Potoo", "Shared/Potoo/Games"])
    }

    @Test(arguments: ["Shared", "Shared/Potoo"], ["Shared/Potoo", "Shared/Potoo/Saves"]) func aLinkInPlaceOfPotoosFoldersIsRefused(folder: String, link: String) async throws {
        let outer = try picked(folder), app = try picked("App"), elsewhere = try picked("Elsewhere/Saves").deletingLastPathComponent()
        let channel = channel(outer, try await prepare(outer)), place = disk.url.appendingPathComponent(link)
        for (target, reason) in [(app, Reason.saveFolderInUse), (elsewhere, .saveFolderUnfit)] {
            try FileManager.default.removeItem(at: place)
            try FileManager.default.createSymbolicLink(at: place, withDestinationURL: target)
            let before = try tree()
            await #expect(throws: reason) { try await prepare(outer, apart: [app]) { _ in Issue.record("nothing is tried out") } }
            #expect(try tree() == before)
        }
        #expect(await channel.status() == .unavailable(.saveFolderUnfit))
    }

    @Test func aFolderReachedThroughALinkIsStillPotoosOwn() async throws {
        let app = try picked("App/Data").deletingLastPathComponent(), link = disk.url.appendingPathComponent("Link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: app)
        await #expect(throws: Reason.saveFolderInUse) { try await prepare(link.appendingPathComponent("Data"), apart: [app]) }
        await #expect(throws: Reason.saveFolderInUse) { try await prepare(app.appendingPathComponent("Data"), apart: [link.appendingPathComponent("Data/Potoo/Later")]) }
    }

    @Test(arguments: [false, true]) func aFolderThatCannotKeepSavesIsLeftAsItWas(isUsed: Bool) async throws {
        let outer = try picked("Shared")
        if isUsed { _ = try picked("Shared/Potoo/Saves/0100F00D00010000") }
        let before = try tree()
        await #expect(throws: Reason.saveFolderUnfit) { try await prepare(outer) { _ throws(Reason) in throw .saveFolderUnfit } }
        #expect(try tree() == before)
    }

    @Test func aChangeTellsOnlyTheGameItWasIn() async throws {
        let outer = try picked("Shared"), (signals, signal) = AsyncStream.makeStream(of: Void.self)
        let channel = channel(outer, try await prepare(outer), signals: signals), saves = SyncedSaves(over: channel, of: ana)
        let other: TitleID = "0100F00D00020000", folder = try await saves.place(of: title, people: [.primary: ana], device: nil).folder(of: .player(.primary))
        let file = try #require(folder).appendingPathComponent("save")
        try Data("1".utf8).write(to: file)
        _ = try await saves.place(of: other, people: [.primary: ana], device: nil)
        var told = channel.changes().makeAsyncIterator()
        try await Task.sleep(for: .milliseconds(300))
        signal.yield()
        try Data("longer".utf8).write(to: file)
        signal.yield()
        #expect(await told.next()?.map(\.lastPathComponent) == ["save"])
        try FileManager.default.removeItem(at: file)
        signal.yield()
        #expect(await told.next()?.map(\.lastPathComponent) == ["save"])
    }
}
