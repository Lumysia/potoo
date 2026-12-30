#if os(macOS) && ENGINE_TRIBESPAD
import PotooInterface
import PotooPC
import PotooTribesPad

extension EngineLinking {
    func addTribesPad(to set: inout EngineSet) {
        set.platforms.append(.pc)
        set.engines.append(gameApp(TribesPadEngine(), name: "TribesPad", savesOf: [GamePlatform.pc.id]))
    }
}
#endif
