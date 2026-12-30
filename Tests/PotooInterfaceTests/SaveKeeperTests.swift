import PotooFakes
import PotooInterface
import Testing

struct SaveKeeperTests {
    private let platforms = try! GamePlatforms([
        GamePlatform(id: "one", name: "One"), GamePlatform(id: "two", name: "Two"), GamePlatform(id: "three", name: "Three"),
    ])
    private let engines = try! EngineRegistry([
        EngineDescriptor(id: "a", name: "A", runtime: FakeEngineRuntime(engine: "a", device: "device"), savesOf: ["one"]),
        EngineDescriptor(id: "b", name: "B", runtime: FakeEngineRuntime(engine: "b", device: "device"), savesOf: ["two"]),
    ])

    @Test func aGameWithNoBuildHasItsSavesKeptByItsPlatformsEngine() throws {
        #expect(try engines.runtime(forSavesOf: "ONE-GAME", among: platforms).engine == "a")
        #expect(try engines.runtime(forSavesOf: "TWO-GAME", among: platforms).engine == "b")
    }

    @Test func aNameIsSearchedForAKnownPlatformsTitleAndEveryKeeperForTheRest() {
        #expect(platforms.title(namedBy: "Old saves [two-0100123456789000] 3") == "TWO-0100123456789000")
        #expect(platforms.title(namedBy: "FOUR-GAME") == nil && platforms.title(namedBy: "0100123456789000") == nil)
        #expect(engines.saveKeepers(among: platforms).map(\.engine) == ["a", "b"])
    }

    @Test(arguments: ["THREE-GAME", "FOUR-GAME"]) func noOtherPlatformsEngineTakesASaveNobodyKeeps(title: String) {
        #expect(throws: Reason.unknownEngine.with(["title": title])) { try engines.runtime(forSavesOf: TitleID(title), among: platforms) }
    }
}
