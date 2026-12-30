@testable import EngineReleases
import Foundation
import PotooInterface
import PotooTestSupport
import Synchronization
import Testing
import ZIPFoundation

@Suite(.timeLimit(.minutes(1))) struct DownloadedFrameworkTests {
    /// GitHub with one repository, whose newest release has the framework.
    private final class World: BundleSigner {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("releases-\(UUID().uuidString)", isDirectory: true)
        let newest = Mutex("1.0")
        let asked = Mutex(0)
        let isOffline = Mutex(false)
        let isDamaged = Mutex(false)
        let certificate = Mutex(true)
        let now = Mutex(Date(timeIntervalSince1970: 1_800_000_000))

        var folder: URL { root.appendingPathComponent("kept", isDirectory: true) }

        func open() -> DownloadedFramework {
            let releases = GitHubReleases("org/engine") { _, _ throws(Reason) in
                self.asked.withLock { $0 += 1 }
                if self.isOffline.withLock({ $0 }) { throw .offline }
                let version = self.newest.withLock { $0 }
                do {
                    let digest = try Digest.sha256(ofFile: try self.archive(version))
                    return Data(#"[{"tag_name": "\#(version)", "draft": false, "prerelease": false, "published_at": "2026-12-26T00:00:00Z", "assets": [{"name": "Engine.xcframework.zip", "browser_download_url": "\#(version)", "digest": "\#(digest.rawValue)"}]}]"#.utf8)
                } catch {
                    throw Reason(error)
                }
            }
            let source = DownloadedFramework.Source(releases: releases, asset: "Engine.xcframework.zip") { download, target throws(Reason) in
                do {
                    if self.isDamaged.withLock({ $0 }) { return try Data("half".utf8).write(to: target) }
                    try FileManager.default.copyItem(at: try self.archive(download.url), to: target)
                } catch {
                    throw Reason(error)
                }
            }
            return DownloadedFramework(in: folder, from: source, signer: self, now: { self.now.withLock { $0 } })
        }

        private func archive(_ version: String) throws -> URL {
            let archive = root.appendingPathComponent("\(version).zip")
            guard !FileManager.default.fileExists(atPath: archive.path) else { return archive }
            let made = root.appendingPathComponent("made-\(version)/Engine.xcframework", isDirectory: true)
            for slice in ["ios-arm64", "ios-arm64-simulator"] {
                let framework = made.appendingPathComponent("\(slice)/Engine.framework", isDirectory: true)
                try FileManager.default.createDirectory(at: framework, withIntermediateDirectories: true)
                try Data("\(slice) \(version)".utf8).write(to: framework.appendingPathComponent("Engine"))
            }
            let list: [String: Any] = ["AvailableLibraries": [
                ["LibraryIdentifier": "ios-arm64-simulator", "LibraryPath": "Engine.framework", "SupportedPlatform": "ios", "SupportedPlatformVariant": "simulator"],
                ["LibraryIdentifier": "ios-arm64", "LibraryPath": "Engine.framework", "SupportedPlatform": "ios"],
            ]]
            try PropertyListSerialization.data(fromPropertyList: list, format: .xml, options: 0).write(to: made.appendingPathComponent("Info.plist"))
            try FileManager.default.zipItem(at: made, to: archive)
            return archive
        }

        func prepare(bundle: URL) throws(Reason) {
            guard certificate.withLock({ $0 }) else { throw .signingCertificateNeeded }
            do {
                try Data("signed".utf8).write(to: bundle.appendingPathComponent("signature"))
            } catch {
                throw Reason(error)
            }
        }

        func blocker(ofBundle bundle: URL) -> Reason? { certificate.withLock { $0 } ? nil : .signingCertificateNeeded }

        func passDay() { now.withLock { $0 += 25 * 3600 } }
        func remove() { try? FileManager.default.removeItem(at: root) }
    }

    private static func text(_ framework: URL) -> String? {
        FileManager.default.contents(atPath: framework.appendingPathComponent("Engine").path).map { String(decoding: $0, as: UTF8.self) }
    }

    @Test func theFirstUseDownloadsAndSignsItAndLaterOnesNeedNoNetwork() async throws {
        let world = World()
        defer { world.remove() }
        let engine = world.open()
        #expect(engine.version.isEmpty && !FileManager.default.fileExists(atPath: engine.framework.path))
        let framework = try await engine.ready()
        #expect(framework == engine.framework && engine.version == "1.0")
        #expect(Self.text(framework) == "ios-arm64 1.0")
        #expect(FileManager.default.fileExists(atPath: framework.appendingPathComponent("signature").path))
        world.isOffline.withLock { $0 = true }
        let later = world.open()
        #expect(try await later.ready().path == framework.path)
    }

    @Test func withoutACertificateNothingIsDownloaded() async throws {
        let world = World()
        defer { world.remove() }
        world.certificate.withLock { $0 = false }
        await #expect(throws: Reason.signingCertificateNeeded) { try await world.open().ready() }
        #expect(world.asked.withLock { $0 } == 0)
    }

    @Test func aNewerReleaseTakesItsPlaceForTheNextGame() async throws {
        let world = World()
        defer { world.remove() }
        let engine = world.open()
        await engine.renew()
        #expect(world.asked.withLock { $0 } == 0)
        let playing = try await engine.ready()
        world.newest.withLock { $0 = "1.1" }
        await engine.renew()
        #expect(engine.version == "1.0")
        world.passDay()
        await engine.renew()
        #expect(engine.version == "1.1" && Self.text(engine.framework) == "ios-arm64 1.1")
        #expect(Self.text(playing) == "ios-arm64 1.0")
        #expect(world.open().version == "1.1")
        #expect(!FileManager.default.fileExists(atPath: playing.path))
    }

    @Test func aDamagedDownloadLeavesTheOneBefore() async throws {
        let world = World()
        defer { world.remove() }
        world.isDamaged.withLock { $0 = true }
        await #expect(throws: Reason.damagedFile.with(["file": "Engine.xcframework.zip"])) { try await world.open().ready() }
        world.isDamaged.withLock { $0 = false }
        let engine = world.open()
        _ = try await engine.ready()
        world.newest.withLock { $0 = "1.1" }
        world.isDamaged.withLock { $0 = true }
        world.passDay()
        await engine.renew()
        let kept = try await engine.ready()
        #expect(engine.version == "1.0" && Self.text(kept) == "ios-arm64 1.0")
    }
}
