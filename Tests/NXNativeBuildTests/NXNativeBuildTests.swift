import EngineTools
import Foundation
@testable import NXNativeBuild
import PotooBuildHost
import PotooConsole
import PotooInterface
import PotooKeeping
import PotooNxnative
import PotooTestSupport
import Testing

struct NXNativeBuildTests {
    @Test func progressLinesBecomeSteps() {
        var progress = NXNativeProgress()
        let lines = [
            #"{"ev": "stage", "k": 1, "n": 6, "name": "extract v65536", "step": "", "t": 1.0}"#,
            #"{"ev": "progress", "k": 1, "name": "extract v65536", "step": "", "done": 512, "total": 1024, "reused": 256, "unit": "B", "est": false, "note": "", "frac": 0.5, "eta": 3, "elapsed": 1.5}"#,
            #"{"ev": "stage_end", "k": 1, "name": "extract v65536", "ok": true, "summary": "2.1 GB, reused (inputs unchanged)", "elapsed": 0.25}"#,
            #"{"ev": "say", "msg": "[RED] something failed"}"#,
            #"{"ev": "say", "msg": "six packages"}"#,
            "not json",
            #"{"ev": "stage", "k": 2, "n": 6, "name": "rewrite", "step": "checking the inputs", "t": 2.0}"#,
        ]
        let taken = lines.map { progress.take($0) }
        let events = taken.flatMap(\.events)
        #expect(events.count == 6)
        guard case let .stepStarted(name, index, count, _) = events[0] else { Issue.record("no start"); return }
        #expect((name, index, count) == ("extract v65536", 0, 6))
        guard case let .stepProgress(work) = events[1] else { Issue.record("no progress"); return }
        #expect(work == EngineStepProgress(work: WorkProgress(done: 512, total: 1024), reused: 256, countsBytes: true))
        guard case let .stepEnded(outcome) = events[2] else { Issue.record("no end"); return }
        #expect(outcome.ok && outcome.elapsed == .milliseconds(250) && outcome.reused == nil)
        guard case let .stepProgress(doing) = events[5] else { Issue.record("no detail"); return }
        #expect(doing == EngineStepProgress(detail: "checking the inputs"))
        #expect(progress.step == "rewrite")
        #expect(taken.compactMap(\.remembered) == ["extract v65536: 2.1 GB, reused (inputs unchanged)", "[RED] something failed", "six packages"])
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

    @Test func itBuildsWithTheXcodeItsShadersWereTestedWith() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "compilers-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = root.appending(path: "engines/abcdef1")
        for folder in ["scripts", "dm/gfx/tools"] { try FileManager.default.createDirectory(at: engine.appending(path: folder), withIntermediateDirectories: true) }
        try Data("""
        import os
        XCODE_VERSION = '27.2'
        def other_metal(): return [] if os.environ['DEVELOPER_DIR'] == '/27.2' else ['other']
        def check_metal():
            print('note: untested')
            return 'too old' if os.environ['DEVELOPER_DIR'] == '/26.0' else ''
        """.utf8).write(to: engine.appending(path: "dm/gfx/tools/own_compilers.py"))
        let picked = { (versions: [String]) async throws -> String? in
            let found = versions.map { Xcode(developer: "/\($0)", compiler: Compiler(version: $0, build: "1", metal: "1")) }
            let builder = NXNativeBuilder(config: NXNativeConfig(repository: "/nowhere", python: SystemPython.path, keys: "/keys"), root: root, xcodes: Xcodes(find: { found }))
            return try await builder.compiler(at: "abcdef1")?.version
        }
        #expect(try await picked(["26.0", "27.2", "27.3"]) == "27.2")
        #expect(try await picked(["26.0", "27.3"]) == "27.3")
        await #expect(throws: Reason.noCompiler.with(["version": "27.2"])) { try await picked(["26.0"]) }
    }

    @Test func argumentsNameOnlyStagedInputsAndExplicitChoices() throws {
        let root = URL(filePath: "/host")
        let builder = NXNativeBuilder(config: NXNativeConfig(repository: "/repo", python: "/py", keys: "/keys/prod.keys"), root: root)
        var manifest = BuildManifest(title: "0100000000010000", engine: NXNativeBuilder.id, engineCommit: "abcdef1", target: BuildTarget(platform: .iOS, minimumOS: OSVersion(26)), base: "sha256:00")
        let job = EngineJob(manifest: manifest, buildKey: "sha256:11", workFolder: root.appending(path: "jobs/j/work"), outputFolder: root.appending(path: "jobs/j/out"), packageFolder: root.appending(path: "staged/packages/p"), codeMods: [root.appending(path: "staged/code-mods/a"), root.appending(path: "staged/code-mods/b")])
        let arguments = try builder.arguments(for: job, gpu: "none")
        #expect(arguments.first == "/host/staged/packages/p")
        #expect(arguments.contains("--no-show-fps"))
        #expect(arguments.split(separator: "--exefs-patches").count == 2)
        #expect(!arguments.contains("--language"))
        #expect(arguments.firstIndex(of: "/host/staged/code-mods/a:/host/staged/code-mods/b") != nil)

        #expect(!arguments.contains("--fallback-icon"))
        var covered = job
        covered.cover = root.appending(path: "chunks/cover")
        #expect(try builder.arguments(for: covered, gpu: "none").split(separator: "--fallback-icon").last?.first == "/host/chunks/cover")

        manifest.options = ["nxnative.unknown": .bool(true)]
        #expect(throws: Reason.self) { try builder.arguments(for: EngineJob(manifest: manifest, buildKey: "sha256:11", workFolder: root, outputFolder: root, packageFolder: root, codeMods: []), gpu: "none") }
    }

    @Test func modPluginsAreNotCodePatches() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "plugins-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for (folder, name) in [("a", "subsdk9"), ("b", "0100000000000000.ips")] {
            try FileManager.default.createDirectory(at: root.appending(path: folder), withIntermediateDirectories: true)
            try Data().write(to: root.appending(path: folder).appending(path: name))
        }
        let builder = NXNativeBuilder(config: NXNativeConfig(repository: "/repo", python: "/py", keys: "/keys"), root: root)
        let manifest = BuildManifest(title: "0100000000010000", engine: NXNativeBuilder.id, engineCommit: "abcdef1", target: BuildTarget(platform: .macOS, minimumOS: OSVersion(26)), base: "sha256:00")
        let job = EngineJob(manifest: manifest, buildKey: "sha256:11", workFolder: root, outputFolder: root, packageFolder: root, codeMods: [root.appending(path: "a"), root.appending(path: "b")])
        let files = try builder.codeFiles(of: job)
        #expect(files.plugins.map(\.lastPathComponent) == ["subsdk9"])
        #expect(files.patches.map(\.lastPathComponent) == ["b"])
        #expect(try builder.arguments(for: job, gpu: "none").contains(root.appending(path: "b").path))
        #expect(!(try builder.arguments(for: job, gpu: "none").contains("--code-plugin")))
        var phone = manifest
        phone.target = BuildTarget(platform: .iOS, minimumOS: OSVersion(26))
        let arguments = try builder.arguments(for: EngineJob(manifest: phone, buildKey: "sha256:11", workFolder: root, outputFolder: root, packageFolder: root, codeMods: [root.appending(path: "a")]), gpu: "none")
        let flag = try #require(arguments.firstIndex(of: "--code-plugin"))
        #expect(arguments[flag + 1] == root.appending(path: "a/subsdk9").path)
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

    @Test func aNupIsReadByTheEngineThatPacksIt() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "nups-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = root.appending(path: "engines/abcdef1")
        for folder in ["scripts", "dm/games/0400ABCD12340000"] { try FileManager.default.createDirectory(at: engine.appending(path: folder), withIntermediateDirectories: true) }
        let reader = engine.appending(path: "scripts/pack_nup.py")
        try Data(Self.fakeReader.utf8).write(to: reader)
        let build = String(repeating: "ab", count: 16)
        try Data("name\tLantern Valley\nbuild\tv65536\t1.0.1\tmain=\(build)\n".utf8).write(to: engine.appending(path: "dm/games/0400ABCD12340000/game.tsv"))
        let files = try [
            "base 0400abcd12340000 65536 0",
            "update 0400abcd12340800 131072 1 CHANGED-FILES.txt",
            "update 0400abcd12340800 196608 1",
            "base 0400abcd12340000 0 0\nupdate 0400abcd12340800 131072 0",
            "addon 0400abcd12341001 0 0",
            "damaged",
        ].enumerated().map { index, text in
            let file = root.appending(path: "\(index).nup")
            try Data(text.utf8).write(to: file)
            return PackageSource(url: file, format: .nup)
        }
        let builder = NXNativeBuilder(config: NXNativeConfig(repository: "/nowhere", python: SystemPython.path, keys: "/keys"), root: root)
        let found = try await builder.describe(files, at: "abcdef1", control: root.appending(path: "control"))
        #expect(found.map { $0?.title } == Array(repeating: "0400ABCD12340000", count: 5) + [nil])
        #expect(found.map { $0?.kind } == [.base, .update, .base, .base, .dlc, nil])
        #expect(found.map { $0?.version } == [65536, 131072, 196608, 131072, 0, nil])
        #expect(found.map { $0?.isLayered } == [false, true, false, false, false, nil])
        #expect(found[0]?.names == ["en-US": "Lantern Valley"])
        #expect(found[0]?.displayVersion == "1.0.1")
        #expect(found[0]?.covers == [:])

        #expect(builder.combines([.nup], layered: false, at: "abcdef1"))
        #expect(builder.combines([.nsp, .nsp], layered: false, at: "abcdef1"))
        #expect(!builder.combines([.nup, .nup], layered: false, at: "abcdef1"))
        #expect(!builder.combines([.nup], layered: true, at: "abcdef1"))
        try Data((Self.fakeReader + "\nclass Game:\n    pass\n").utf8).write(to: reader)
        #expect(builder.combines([.nup, .nup], layered: true, at: "abcdef1"))
        #expect(!builder.combines([.nup, .nsp], layered: false, at: "abcdef1"))
    }

    private static let fakeReader = """
    from pathlib import Path

    KINDS = ('base', 'update', 'addon')
    STANDALONE, T_NACP, NO_DIR = 1, 2, None

    class Error(Exception): pass

    class Package:
        def __init__(self, line):
            kind, title, version, flags, *self.root = line.split()
            self.kind, self.title_id, self.version, self.flags = KINDS.index(kind), int(title, 16), int(version), int(flags)
            self.exefs = self.romfs = [] if kind == 'addon' else ['main', 'main.npdm']
        def meta(self): return {}

    class Nup:
        def __init__(self, path):
            self.path, text = path, Path(path).read_text()
            if text == 'damaged': raise Error('damaged')
            self.packages = [Package(line) for line in text.splitlines()]
        def __enter__(self): return self
        def __exit__(self, *error): pass
        def tree_bytes(self, folder): return 1
        def child(self, folder, name): return name.decode() if name.decode() in folder else None
        def read(self, file): return file
        def head(self, file, count): return bytes(0x40) + bytes.fromhex('ab' * 16) + bytes(16)

    def program_id(npdm, where): return 0x0400ABCD12340000
    def scan(nup):
        base = next((package for package in nup.packages if package.kind == 0), None)
        return 0x0400ABCD12340000, base, {package.version: package for package in nup.packages if package.kind == 1}, {}
    def app_package(nup): return nup.packages[0]
    def nacp_ids(package): return None, None
    def icon_of(meta): return None
    def display_label(package): return ''
    """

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

        let builder = NXNativeBuilder(config: NXNativeConfig(repository: "/repo", python: "/py", keys: "/keys"), root: root)
        let manifest = BuildManifest(title: "0100000000010000", engine: NXNativeBuilder.id, engineCommit: "abcdef1", target: BuildTarget(platform: .macOS, minimumOS: OSVersion(26)), base: "sha256:00")
        let job = EngineJob(manifest: manifest, buildKey: "sha256:11", workFolder: root, outputFolder: out, packageFolder: root, codeMods: [])
        let arguments = try builder.arguments(for: job, gpu: "none")
        #expect(arguments.contains(out.appending(path: "Game.app").path))
        #expect(arguments.joined(separator: " ").contains("--platform mac-app --romfs separate --shaders separate --pipelines separate"))
    }
}
