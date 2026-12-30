#if os(macOS) && (ENGINE_MACNATIVE || ENGINE_S2ARM || ENGINE_PPSSPP || ENGINE_TRIBESPAD)
import PotooGameApps
import PotooInterface
import PotooKeeping
#if ENGINE_MACNATIVE
import PotooMacNative
#endif
#if ENGINE_S2ARM
import PotooS2Arm
#endif

extension EngineLinking {
    /// An engine whose games are apps of their own.
    func gameApp(_ engine: any GameAppEngine, name: String, savesOf platforms: Set<GamePlatformID> = []) -> EngineDescriptor {
        let runtime = GameAppRuntime(engine, places: folders, saves: saves, keeper: keeper, launcher: ChildGames())
        return EngineDescriptor(id: engine.id, name: name, runtime: runtime, mods: engine.capabilities, savesOf: platforms)
    }

    #if ENGINE_MACNATIVE
    func addMacNative(to set: inout EngineSet) {
        set.engines.append(gameApp(MacNativeEngine(screenshots: place.screenshots), name: "MacNativeGames"))
    }
    #endif

    #if ENGINE_S2ARM
    func addS2Arm(to set: inout EngineSet) {
        set.engines.append(gameApp(S2ArmEngine(), name: "S2Arm"))
    }
    #endif
}
#endif
