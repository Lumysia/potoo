#if ENGINE_PPSSPP
import Foundation
import PotooGameApps
import PotooInterface
import PotooKeeping
import PotooPPSSPP
import PotooPSP

extension EngineLinking {
    mutating func addPPSSPP(to set: inout EngineSet) {
        set.platforms.append(.psp)
        set.roomServers.append(PSPGroupServer())
        mods.append((.psp, PSPMods()))
        cheats.append((.psp, PSPCheats(files: place.files)))
        #if os(macOS)
        set.engines.append(gameApp(PSPEngine(), name: "PPSSPP", savesOf: [GamePlatform.psp.id]))
        #else
        let carried = CarriedPSPEngine(in: .main), rooms = PSPRooms(), turns = PSPEngineTurns()
        let engine = PSPEngine(carried: carried?.framework, signer: signer, rooms: rooms), launcher = PSPGames(rooms, turns: turns)
        let keeper = KeptHere(SessionKeeping(GameKeeper(engine, places: folders, saves: saves), saves: saves, history: place.history, launcher: launcher))
        let runtime = GameAppRuntime(engine, places: folders, saves: saves, keeper: keeper, launcher: launcher, signer: signer)
        set.engines.append(EngineDescriptor(id: engine.id, name: "PPSSPP", runtime: runtime, mods: engine.capabilities, savesOf: [GamePlatform.psp.id]))
        if let carried { set.preparers.append(PSPPreparer(PSPEngineReader(carried.framework, turns: turns), version: carried.version)) }
        #endif
    }
}
#endif
