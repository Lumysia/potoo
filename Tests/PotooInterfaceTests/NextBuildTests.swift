import Foundation
import PotooFakes
import PotooInterface
import Testing

struct NextBuildTests {
    private let phone = DeviceInfo(id: "phone", deviceClass: .iPhone, os: OSVersion(26), gpuArchitecture: "g17p")

    private let engines = try! EngineRegistry([EngineDescriptor(id: "engine", name: "Engine", runtime: FakeEngineRuntime(device: "device"))])

    private func catalog(_ game: HostGame) -> HostCatalog {
        let traits = EngineTraits(engine: "engine", name: "Engine", targets: [EngineTarget(device: .iPhone, minimumOS: OSVersion(26))], buildsOn: [.macOS])
        return HostCatalog(games: [game], engines: [EngineOffer(traits: traits, versions: [EngineVersion(name: "1", commit: "a"), EngineVersion(name: "2", commit: "b")], current: "b")], published: Date())
    }

    private func versions(_ updates: Digest?...) -> [HostGame.Version] {
        updates.map { HostGame.Version(update: $0, number: 0, engines: ["engine": [.iPhone]]) }
    }

    private func artifact(commit: String, library: Digest, dlc: [Chunk] = []) -> ArtifactManifest {
        ArtifactManifest(engine: "engine", engineCommit: commit, title: "0100aaaa00010000", gameBuild: "build", buildKey: "key", chunks: [
            Chunk(role: .code, digest: Digest("code-\(commit)"), size: 120),
            Chunk(role: .shaderLibrary, digest: library, size: 2700),
            Chunk(role: .gameData, digest: "data", size: 9000),
        ] + dlc)
    }

    @Test func aPartTheHostKeepsStillCountsWhenTheDeviceHasAnotherOne() {
        let next = NextBuild(after: artifact(commit: "b", library: "library-2"), platform: .iOS, sources: ["base"], remade: [.code])
        #expect(GameUpdate.Estimate(from: artifact(commit: "a", library: "library-2"), to: next, on: phone) == GameUpdate.Estimate(download: 120, remakesShaders: false))
        #expect(GameUpdate.Estimate(from: artifact(commit: "a", library: "library-1"), to: next, on: phone) == GameUpdate.Estimate(download: 2820, remakesShaders: false))
    }

    @Test func onlyTheForecastForTheDevicesPlatformAndGameFilesIsUsed() {
        let installed = artifact(commit: "a", library: "library")
        let withDLC = artifact(commit: "a", library: "library", dlc: [Chunk(role: .dlc, digest: "dlc", size: 500)])
        let game = HostGame(title: installed.title, name: "Made-up Game", base: "base", versions: versions("update", "newer"), next: [
            NextBuild(after: installed, platform: .macOS, sources: ["base", "update"], remade: [.code, .shaderLibrary]),
            NextBuild(after: withDLC, platform: .iOS, sources: ["base", "update", "dlc"], remade: [.code, .shaderLibrary]),
            NextBuild(after: installed, platform: .iOS, sources: ["base", "update"], remade: [.code]),
        ])
        let catalog = catalog(game)
        var choice = PlayChoice(title: installed.title, host: "host", base: "base", update: "update", chosen: Date())
        #expect(catalog.update(of: installed, choice: choice, on: phone, with: engines)?.estimate == GameUpdate.Estimate(download: 120, remakesShaders: false))
        choice.update = "newer"
        #expect(catalog.update(of: installed, choice: choice, on: phone, with: engines) == GameUpdate())
        #expect(catalog.update(of: artifact(commit: "b", library: "library"), choice: choice, on: phone, with: engines) == nil)
        choice.engine = EnginePick(engine: "engine", commit: "a")
        #expect(catalog.update(of: installed, choice: choice, on: phone, with: engines) == nil)
    }

    @Test func aFirstDownloadCountsEveryPartTheDeviceTakes() {
        let shaders = Chunk(role: .shaderLibrary, digest: "library-g17p", size: 2700, variant: "g17p")
        let other = Chunk(role: .shaderLibrary, digest: "library-g16", size: 2500, variant: "g16")
        let built = artifact(commit: "a", library: "library", dlc: [shaders, other])
        let game = HostGame(title: built.title, name: "Made-up Game", base: "base", versions: versions(nil, "update"), next: [
            NextBuild(after: built, platform: .macOS, sources: ["base", "update"]),
            NextBuild(after: built, platform: .iOS, sources: ["base", "update"]),
        ])
        var choice = PlayChoice(title: built.title, host: "host", base: "base", update: "update", chosen: Date())
        #expect(catalog(game).download(of: choice, on: phone, with: engines) == Int64(120 + 2700 + 9000 + 2700))
        choice.update = nil
        #expect(catalog(game).download(of: choice, on: phone, with: engines) == nil)
        choice.update = "update"
        choice.base = "other-base"
        #expect(catalog(game).download(of: choice, on: phone, with: engines) == nil)
    }

    @Test func aCatalogFromAHostThatSaysNothingStillReads() throws {
        let game = HostGame(title: "0100aaaa00010000", name: "Made-up Game", base: "base", versions: [])
        let bytes = try Wire.encode(game)
        #expect(!String(decoding: bytes, as: UTF8.self).contains("next"))
        #expect(try Wire.decode(HostGame.self, from: bytes) == game)
    }
}
