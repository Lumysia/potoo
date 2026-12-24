import Foundation
@testable import NXNativeBuild
import PotooBuildHost
import PotooInterface
import PotooNxnative
import Synchronization
import Testing

struct NXNativeBuildTests {
    @Test func progressLinesBecomeSteps() {
        let seen = Mutex<[EngineBuildEvent]>([])
        let reader = StreamReader { event in seen.withLock { $0.append(event) } }
        let lines = [
            #"{"ev": "stage", "k": 1, "n": 6, "name": "extract v65536", "step": "", "t": 1.0}"#,
            #"{"ev": "progress", "k": 1, "name": "extract v65536", "step": "", "done": 512, "total": 1024, "unit": "B", "est": false, "note": "", "frac": 0.5, "eta": 3, "elapsed": 1.5}"#,
            #"{"ev": "stage_end", "k": 1, "name": "extract v65536", "ok": true, "summary": "2.1 GB, reused (inputs unchanged)", "elapsed": 0.25}"#,
            #"{"ev": "say", "msg": "[RED] something failed"}"#,
            #"{"ev": "say", "msg": "six packages"}"#,
            "not json",
            #"{"ev": "stage", "k": 2, "n": 6, "name": "rewrite", "step": "checking the inputs", "t": 2.0}"#,
        ]
        for line in lines { reader.read(line) }
        let events = seen.withLock { $0 }
        #expect(events.count == 6)
        guard case let .stepStarted(name, index, count) = events[0] else { Issue.record("no start"); return }
        #expect((name, index, count) == ("extract v65536", 0, 6))
        guard case let .stepProgress(work) = events[1] else { Issue.record("no progress"); return }
        #expect(work == EngineStepProgress(work: WorkProgress(done: 512, total: 1024), countsBytes: true, remaining: .seconds(3)))
        guard case let .stepEnded(outcome) = events[2] else { Issue.record("no end"); return }
        #expect(outcome.ok && outcome.elapsed == .milliseconds(250) && outcome.reused == nil)
        guard case let .stepProgress(doing) = events[5] else { Issue.record("no detail"); return }
        #expect(doing == EngineStepProgress(detail: "checking the inputs"))
        #expect(reader.currentStep == "rewrite")
        #expect(reader.tail == ["extract v65536: 2.1 GB, reused (inputs unchanged)", "[RED] something failed", "six packages"])
    }

    @Test func aMacAppIsAGameWhenTheEnginePackedIt() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "games-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        for (name, info) in [("Game", ["DMTitleID": "0100F2C0115B6000"]), ("Notes", ["CFBundleName": "Notes"])] {
            let contents = folder.appending(path: "\(name).app/Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0).write(to: contents.appending(path: "Info.plist"))
        }
        #expect(MainModule.title(of: folder.appending(path: "Game.app")) == TitleID("0100F2C0115B6000"))
        #expect(MainModule.title(of: folder.appending(path: "Notes.app")) == nil)
        #expect(MainModule.title(of: folder.appending(path: "Gone.app")) == nil)
    }

    @Test func theMainModuleBuildIdComesFromTheFrameworkInfoPlist() throws {
        let framework = FileManager.default.temporaryDirectory.appending(path: "framework-\(UUID().uuidString)/DmGame.framework")
        defer { try? FileManager.default.removeItem(at: framework.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: framework, withIntermediateDirectories: true)
        let plist = try PropertyListSerialization.data(fromPropertyList: ["DMTitleID": "0100000000010000", "DMBuildID": "0123456789ABCDEF0123456789ABCDEF"], format: .xml, options: 0)
        try plist.write(to: framework.appending(path: "Info.plist"))
        #expect(try MainModule.buildID(infoPlist: framework.appending(path: "Info.plist")) == GameBuildID("0123456789ABCDEF0123456789ABCDEF"))
        try PropertyListSerialization.data(fromPropertyList: ["DMTitleID": "0100000000010000"], format: .xml, options: 0).write(to: framework.appending(path: "Info.plist"))
        #expect(throws: Reason.self) { try MainModule.buildID(infoPlist: framework.appending(path: "Info.plist")) }
    }

    @Test func argumentsNameOnlyStagedInputsAndExplicitChoices() throws {
        let root = URL(filePath: "/host")
        let builder = NXNativeBuilder(config: NXNativeConfig(repository: "/repo", engineCommit: "abcdef1", python: "/py", keys: "/keys/prod.keys"), root: root)
        var manifest = BuildManifest(title: "0100000000010000", engine: NXNativeBuilder.id, engineCommit: "abcdef1", target: BuildTarget(platform: .iOS, minimumOS: OSVersion(26)), base: "sha256:00")
        let job = EngineJob(manifest: manifest, buildKey: "sha256:11", workFolder: root.appending(path: "jobs/j/work"), outputFolder: root.appending(path: "jobs/j/out"), packageFolder: root.appending(path: "staged/packages/p"), codeMods: [root.appending(path: "staged/code-mods/a"), root.appending(path: "staged/code-mods/b")])
        let arguments = try builder.arguments(for: job, gpu: "none")
        #expect(arguments.first == "/host/staged/packages/p")
        #expect(arguments.contains("--no-show-fps"))
        #expect(arguments.split(separator: "--exefs-patches").count == 2)
        #expect(!arguments.contains("--language"))
        #expect(arguments.firstIndex(of: "/host/staged/code-mods/a:/host/staged/code-mods/b") != nil)

        manifest.options = ["nxnative.unknown": .bool(true)]
        #expect(throws: Reason.self) { try builder.arguments(for: EngineJob(manifest: manifest, buildKey: "sha256:11", workFolder: root, outputFolder: root, packageFolder: root, codeMods: []), gpu: "none") }
    }

    @Test func contentMetasSayWhatEachPackageIs() {
        let listing = """
        package 0 aaaa
        content Patch 0100abcd12340800 65536
        package 1 bbbb
        [RED] package 1: no content meta
        package 2 cccc
        content Application 0100abcd12340000 0
        package 3 dddd
        content AddOnContent 0100abcd12341003 0
        """
        let found = NXNativeBuilder.descriptions(fromContents: listing, count: 4)
        #expect(found[0] == SourceDescription(title: "0100ABCD12340000", kind: .update, version: 65536))
        #expect(found[1] == nil)
        #expect(found[2] == SourceDescription(title: "0100ABCD12340000", kind: .base, version: 0))
        #expect(found[3] == SourceDescription(title: "0100ABCD12340000", kind: .dlc, version: 0))
    }

    @Test func aFrameworkFolderBecomesChunksWithALayout() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "framework-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let out = root.appending(path: "out")
        let files = ["DmGame.framework/DmGame", "DmGame.framework/dm/launcher.json", "shaders/b-0123.img", "pipelines/applegpu_g17p.mtl4a", "pipelines/prebuilt.tsv", "data/romfs.img", "data/aoc/1.img", "data/html/manual/index.html"]
        for file in files {
            let url = out.appending(path: file)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(file.utf8).write(to: url)
        }
        let parts = try BuildOutput(folder: out, layout: BuildOutput.framework, archives: root.appending(path: "archives")).parts()
        #expect(parts.map(\.path) == ["DmGame.framework", "shaders/b-0123.img", "data/aoc/1.img", "data/html", "data/romfs.img"])
        #expect(parts.map(\.role) == [.code, .shaderLibrary, .dlc, .gameData, .gameData])
        #expect(parts.map(\.isArchive) == [true, false, false, true, false])
        let pipelines = try BuildOutput(folder: out, layout: BuildOutput.framework, archives: root.appending(path: "archives")).pipelines(for: "applegpu_g17p")
        #expect(pipelines.path == "pipelines")
        #expect(pipelines.isArchive)
        #expect(pipelines.variant == "applegpu_g17p")
        #expect(pipelines.role == .pipelines)
    }

    @Test func aMacAppAndItsFoldersBecomeTheSamePlacedLayout() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "macapp-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let out = root.appending(path: "out")
        for file in ["Game.app/Contents/MacOS/nxnative", "Game.app/Contents/Info.plist", "Game.shaders/b-0123.img", "Game.data/romfs.img", "Game.data/aoc/2.img"] {
            let url = out.appending(path: file)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(file.utf8).write(to: url)
        }
        let output = BuildOutput(folder: out, layout: BuildOutput.macApp, archives: root.appending(path: "archives"))
        let parts = try output.parts()
        #expect(parts.map(\.path) == ["Game.app", "shaders/b-0123.img", "data/aoc/2.img", "data/romfs.img"])
        #expect(parts.map(\.role) == [.code, .shaderLibrary, .dlc, .gameData])
        #expect(throws: Reason.self) { try output.pipelines(for: "applegpu_g17g") }
        for file in ["Game.pipelines/applegpu_g17g.mtl4a", "Game.pipelines/prebuilt.tsv"] {
            let url = out.appending(path: file)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(file.utf8).write(to: url)
        }
        let pipelines = try output.pipelines(for: "applegpu_g17g")
        #expect(pipelines.path == "pipelines")
        #expect(pipelines.variant == "applegpu_g17g")
        #expect(try output.parts().map(\.path) == parts.map(\.path))

        let builder = NXNativeBuilder(config: NXNativeConfig(repository: "/repo", engineCommit: "abcdef1", python: "/py", keys: "/keys"), root: root)
        let manifest = BuildManifest(title: "0100000000010000", engine: NXNativeBuilder.id, engineCommit: "abcdef1", target: BuildTarget(platform: .macOS, minimumOS: OSVersion(26)), base: "sha256:00")
        let job = EngineJob(manifest: manifest, buildKey: "sha256:11", workFolder: root, outputFolder: out, packageFolder: root, codeMods: [])
        let arguments = try builder.arguments(for: job, gpu: "none")
        #expect(arguments.contains(out.appending(path: "Game.app").path))
        #expect(arguments.joined(separator: " ").contains("--platform mac-app --romfs separate --shaders separate --pipelines separate"))
    }
}

struct ControlArtTests {
    @Test func iconsAreKeyedByTheirLanguagesTagAndAMissingFolderMeansNoArtRead() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "control-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(NXNativeBuilder.covers(in: folder) == nil)
        let title = folder.appending(path: "0100ABCD12340000")
        try FileManager.default.createDirectory(at: title, withIntermediateDirectories: true)
        for name in ["icon_AmericanEnglish.jpg", "icon_SimplifiedChinese.jpg", "icon_Klingon.jpg", "control.nacp"] {
            try Data(name.utf8).write(to: title.appending(path: name))
        }
        let covers = try #require(NXNativeBuilder.covers(in: folder))
        #expect(Set(covers.keys) == ["en-US", "zh-Hans"])
        #expect(covers["zh-Hans"]?.lastPathComponent == "icon_SimplifiedChinese.jpg")
    }
}

struct ControlDataTests {
    @Test func theDisplayVersionIsReadFromTheControlDataAndAnEmptyFieldMeansNone() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "control-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let title = folder.appending(path: "0100ABCD12340000")
        try FileManager.default.createDirectory(at: title, withIntermediateDirectories: true)
        var nacp = Data(count: 0x4000)
        try nacp.write(to: title.appending(path: "control.nacp"))
        #expect(NXNativeBuilder.controlData(in: folder).flatMap(ControlPlay.displayVersion(in:)) == nil)
        nacp.replaceSubrange(0x3060..<0x3066, with: Data("1.2.0\u{0}".utf8))
        try nacp.write(to: title.appending(path: "control.nacp"))
        #expect(NXNativeBuilder.controlData(in: folder).flatMap(ControlPlay.displayVersion(in:)) == "1.2.0")
    }
}

struct ShopArtTests {
    @Test func aTitleIsAskedForByItsUppercaseId() {
        #expect(ShopArt.bannerURL(of: "01006f8002326000").absoluteString == "https://api.nlib.cc/nx/01006F8002326000/banner")
    }

    @Test func aJpegIsTheBannerAMissingTitleHasNoneAndAnythingElseIsUnknown() throws {
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 1, 2])
        #expect(try ShopArt.banner(from: jpeg, status: 200) == jpeg)
        #expect(try ShopArt.banner(from: Data(#"{"success":false}"#.utf8), status: 404) == nil)
        #expect(throws: Reason.unexpected) { try ShopArt.banner(from: Data("<html>".utf8), status: 200) }
        #expect(throws: Reason.unexpected) { try ShopArt.banner(from: Data(), status: 503) }
    }
}
