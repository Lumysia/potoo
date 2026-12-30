#if ENGINE_PPSSPP
#if ENGINE_PPSSPP_DOWNLOADED
import EngineReleases
#endif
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
        #if ENGINE_PPSSPP_DOWNLOADED
        let downloaded = signer.map { DownloadedFramework(in: folders.folder(of: .ppsspp).appendingPathComponent("framework", isDirectory: true), from: .ppsspp, signer: $0) }
        if let downloaded { Task { await downloaded.renew() } }
        let shared: (any PSPSharedEngine)? = downloaded
        #else
        let shared: (any PSPSharedEngine)? = CarriedPSPEngine(in: .main)
        #endif
        let rooms = PSPRooms(), turns = PSPEngineTurns()
        let engine = PSPEngine(shared: shared, signer: signer, rooms: rooms), launcher = PSPGames(rooms, turns: turns)
        let keeper = KeptHere(SessionKeeping(GameKeeper(engine, places: folders, saves: saves), saves: saves, history: place.history, launcher: launcher))
        let runtime = GameAppRuntime(engine, places: folders, saves: saves, keeper: keeper, launcher: launcher, signer: signer)
        set.engines.append(EngineDescriptor(id: engine.id, name: "PPSSPP", runtime: runtime, mods: engine.capabilities, savesOf: [GamePlatform.psp.id]))
        if let shared { set.preparers.append(PSPPreparer(PSPEngineReader(shared, turns: turns)) { shared.version }) }
        #endif
    }
}

#if os(iOS) && ENGINE_PPSSPP_DOWNLOADED
extension DownloadedFramework: PSPSharedEngine {
    package var isSignedHere: Bool { true }
}

extension DownloadedFramework.Source {
    fileprivate static let ppsspp = Self(releases: GitHubReleases(PSPGame.engineRepository, get: GitHubReleases.session), asset: "PPSSPP.xcframework.zip")
}
#endif
#endif
