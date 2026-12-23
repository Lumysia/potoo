import Foundation
import PotooFakes
import PotooInterface
import PotooTestSupport
import Testing

@Suite struct HandoverTests {
    static let host: PersonID = "build-host"

    /// A build installed on one device, and the files a host on this Mac would store for its chunks.
    struct Source {
        let digests: [Digest]
        let folder: URL
        let chunks: FakeThisMacChunks
        let files: [Digest: URL]

        init(of build: InstalledBuild, on device: DeviceInfo, in parent: URL = FileManager.default.temporaryDirectory) async throws {
            digests = build.artifact.chunks(for: device).map(\.digest).sorted()
            folder = parent.appendingPathComponent("potoo-host-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            chunks = FakeThisMacChunks(host: HandoverTests.host)
            var files: [Digest: URL] = [:]
            for digest in digests {
                let copy = folder.appendingPathComponent(UUID().uuidString)
                try FileManager.default.copyItem(at: try #require(build.files[digest]), to: copy)
                try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: copy.path)
                await chunks.hold(digest, at: copy)
                files[digest] = copy
            }
            self.files = files
        }

        func remove() {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    static func source(in parent: URL = FileManager.default.temporaryDirectory) async throws -> (Source, codeBytes: Int64) {
        let rig = try await Rig.make()
        let build = try await rig.install()
        let source = try await Source(of: build, on: rig.device, in: parent)
        let code = build.artifact.chunks(for: rig.device).filter { $0.role == .code }.reduce(0) { $0 + $1.size }
        await rig.finish()
        return (source, code)
    }

    static func identity(_ url: URL) -> [UInt64]? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let file = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value,
              let volume = (attributes[.systemNumber] as? NSNumber)?.uint64Value else { return nil }
        return [volume, file]
    }

    static func linkCount(_ url: URL) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: url.path)[.referenceCount]) as? NSNumber)?.intValue ?? 0
    }

    static func size(_ url: URL) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.int64Value ?? 0
    }

    static func storedBytes(of rig: Rig) -> Int64 {
        let folder = rig.storage.folder(.installs).appending(path: "chunks")
        return rig.chunkFiles().reduce(0) { $0 + size(folder.appending(path: $1)) }
    }

    static func fetched(by rig: Rig, among digests: [Digest]) async -> [Digest] {
        await rig.client.fetched.filter { digests.contains($0) }.sorted()
    }

    static func verifiedOnlyInTheStore(by rig: Rig) async -> Bool {
        let root = rig.storage.folder(.installs).standardizedFileURL.path + "/"
        return await rig.client.verified.allSatisfy { $0.standardizedFileURL.path.hasPrefix(root) }
    }

    static let otherVolume = URL(fileURLWithPath: "/dev/shm")

    static let hasOtherVolume = FileManager.default.fileExists(atPath: otherVolume.path) && identity(otherVolume)?.first != identity(FileManager.default.temporaryDirectory)?.first

    @Test("a chunk the host on this Mac stores is linked, not fetched")
    func linksInsteadOfFetching() async throws {
        let (source, _) = try await Self.source()
        defer { source.remove() }
        let rig = try await Rig.make(thisMacChunks: source.chunks)
        let build = try await rig.install()

        #expect(await Self.fetched(by: rig, among: source.digests).isEmpty)
        for digest in source.digests {
            let stored = try #require(build.files[digest])
            #expect(Self.identity(stored) == Self.identity(try #require(source.files[digest])))
            #expect(Self.linkCount(stored) == 2)
        }
        #expect(await Self.verifiedOnlyInTheStore(by: rig))
        await rig.finish()
    }

    @Test("chunks the host doesn't store are fetched next to linked ones")
    func fetchesWhatTheHostLacks() async throws {
        let (source, _) = try await Self.source()
        defer { source.remove() }
        let lacking = try #require(source.digests.first)
        await source.chunks.drop(lacking)
        let rig = try await Rig.make(thisMacChunks: source.chunks)
        let build = try await rig.install()

        #expect(await Self.fetched(by: rig, among: source.digests) == [lacking])
        #expect(Self.linkCount(try #require(build.files[lacking])) == 1)
        await rig.finish()
    }

    @Test("a host that isn't the one this Mac runs is not linked from")
    func onlyTheHostOfThisMac() async throws {
        let (source, _) = try await Self.source()
        defer { source.remove() }
        let stranger = FakeThisMacChunks(host: "someone-else")
        for (digest, file) in source.files { await stranger.hold(digest, at: file) }
        let rig = try await Rig.make(thisMacChunks: stranger)
        try await rig.install()

        #expect(await Self.fetched(by: rig, among: source.digests) == source.digests)
        await rig.finish()
    }

    @Test("a file that can't be linked is fetched instead")
    func fallsBackWhenLinkFails() async throws {
        let (source, _) = try await Self.source()
        defer { source.remove() }
        let broken = try #require(source.digests.first)
        try FileManager.default.removeItem(at: try #require(source.files[broken]))
        let rig = try await Rig.make(thisMacChunks: source.chunks)
        let build = try await rig.install()

        #expect(await Self.fetched(by: rig, among: source.digests) == [broken])
        #expect(await rig.state().preparation == nil)
        #expect(Self.linkCount(try #require(build.files[broken])) == 1)
        await rig.finish()
    }

    @Test("a file that isn't the chunk is fetched instead and the host's file stays as it was")
    func damagedHostFileIsFetched() async throws {
        let (source, _) = try await Self.source()
        defer { source.remove() }
        let damaged = try #require(source.digests.first)
        let file = try #require(source.files[damaged])
        let original = try Data(contentsOf: file)
        let wrong = Data(repeating: 0x5a, count: original.count)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        try wrong.write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.path)
        let rig = try await Rig.make(thisMacChunks: source.chunks)
        let build = try await rig.install()

        #expect(await Self.fetched(by: rig, among: source.digests) == [damaged])
        #expect(try Data(contentsOf: try #require(build.files[damaged])) == original)
        #expect(try Data(contentsOf: file) == wrong)
        await rig.finish()
    }

    @Test("a file on another volume is fetched", .enabled(if: HandoverTests.hasOtherVolume))
    func otherVolumeIsFetched() async throws {
        let (source, _) = try await Self.source(in: Self.otherVolume)
        defer { source.remove() }
        let rig = try await Rig.make(thisMacChunks: source.chunks)
        let build = try await rig.install()

        #expect(await Self.fetched(by: rig, among: source.digests) == source.digests)
        for digest in source.digests {
            #expect(Self.identity(try #require(build.files[digest])) != Self.identity(try #require(source.files[digest])))
        }
        await rig.finish()
    }

    @Test("the space check counts linked chunks as nothing")
    func spaceCheck() async throws {
        let (source, code) = try await Self.source()
        defer { source.remove() }
        let tight = FreeSpace.reserve + code

        let without = try await Rig.make(availableBytes: tight)
        try await without.installer.prepare(without.title, on: nil)
        try await eventually { if case .failed(let reason) = await without.state().preparation { reason.code == Reason.notEnoughSpace.code } else { false } }
        await without.finish()

        let linked = try await Rig.make(availableBytes: tight, thisMacChunks: source.chunks)
        let build = try await linked.install()
        #expect(source.digests.allSatisfy { build.files[$0] != nil })
        await linked.finish()
    }

    @Test("a reclaim offer leaves out chunks the host still holds, and counts them once it drops them")
    func reclaimCounting() async throws {
        let (source, code) = try await Self.source()
        defer { source.remove() }
        let rig = try await Rig.make(thisMacChunks: source.chunks)
        try await rig.install()
        let held = source.files.values.reduce(Int64(0)) { $0 + Self.size($1) }

        try await eventually {
            let offer = await rig.installer.reclaimable().first { $0.kind == .installed }
            return offer?.bytes == code + Self.storedBytes(of: rig) - held
        }

        let dropped = try #require(source.digests.first)
        let size = Self.size(try #require(source.files[dropped]))
        await source.chunks.drop(dropped)
        try await eventually {
            let offer = await rig.installer.reclaimable().first { $0.kind == .installed }
            return offer?.bytes == code + Self.storedBytes(of: rig) - held + size
        }
        await rig.finish()
    }

    @Test("a reclaim offer tells what the host holds apart from the rest, and sharing never changes how big the game is")
    func sharingKeepsTheSize() async throws {
        let (source, _) = try await Self.source()
        defer { source.remove() }
        let plain = try await Rig.make()
        let alone = try await Self.twoBuilds(on: plain)
        let linked = try await Rig.make(thisMacChunks: source.chunks)
        let shared = try await Self.twoBuilds(on: linked)

        #expect(alone.installed.shared == 0 && alone.previous.shared == 0)
        #expect(shared.installed.shared > 0 && shared.previous.shared > 0)
        #expect(shared.installed.bytes + shared.installed.shared == alone.installed.bytes)
        #expect(shared.previous.bytes + shared.previous.shared == alone.previous.bytes)
        await plain.finish()
        await linked.finish()
    }

    static func twoBuilds(on rig: Rig) async throws -> (installed: Reclaimable, previous: Reclaimable) {
        let first = try await rig.joined(try await rig.install())
        await rig.installer.firstLaunchEnded(rig.title, request: first.request, playable: true)
        _ = try await rig.joined(try await rig.choose(Rig.choice(update: Rig.game.versions[1].update)))
        let offers = await rig.installer.reclaimable()
        return (try #require(offers.first { $0.kind == .installed }), try #require(offers.first { $0.kind == .fallback }))
    }

    @Test("stored copies of what the host holds become links at the next start")
    func sharesAtStart() async throws {
        let rig = try await Rig.make()
        let build = try await rig.joined(try await rig.install())
        let source = try await Source(of: build, on: rig.device)
        defer { source.remove() }
        for digest in source.digests {
            #expect(Self.identity(try #require(build.files[digest])) != Self.identity(try #require(source.files[digest])))
        }
        let before = rig.chunkFiles()

        _ = try await rig.reopened(client: rig.client, thisMacChunks: source.chunks)
        try await eventually {
            source.digests.allSatisfy { Self.identity(build.files[$0] ?? source.folder) == Self.identity(source.files[$0] ?? source.folder) }
        }
        #expect(rig.chunkFiles() == before)
        #expect(await Self.verifiedOnlyInTheStore(by: rig))
        await rig.finish()
    }

    @Test("the start leaves the chunks of a build a session runs as they are")
    func runningBuildIsLeftAlone() async throws {
        let rig = try await Rig.make()
        let build = try await rig.install()
        let source = try await Source(of: build, on: rig.device)
        defer { source.remove() }
        let session = try await rig.engine.start(SessionPlan(build: build, saves: .localOnly))

        _ = try await rig.reopened(thisMacChunks: source.chunks)
        try await Task.sleep(for: .milliseconds(300))
        for digest in source.digests {
            #expect(Self.identity(try #require(build.files[digest])) != Self.identity(try #require(source.files[digest])))
        }
        await (session as? FakeEngineSession)?.end(.exited)
        await rig.finish()
    }
}
