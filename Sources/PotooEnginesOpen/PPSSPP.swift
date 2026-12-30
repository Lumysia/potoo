#if ENGINE_PPSSPP
import EngineReleases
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
        let downloaded = signer.map { DownloadedFramework(in: folders.folder(of: .ppsspp).appendingPathComponent("framework", isDirectory: true), from: .ppsspp, signer: $0) }
        if let downloaded { Task { await downloaded.renew() } }
        let rooms = PSPRooms(), turns = PSPEngineTurns()
        let engine = PSPEngine(shared: downloaded, rooms: rooms), launcher = PSPGames(rooms, turns: turns)
        let keeper = KeptHere(SessionKeeping(GameKeeper(engine, places: folders, saves: saves), saves: saves, history: place.history, launcher: launcher))
        let runtime = GameAppRuntime(engine, places: folders, saves: saves, keeper: keeper, launcher: launcher, signer: signer)
        set.engines.append(EngineDescriptor(id: engine.id, name: "PPSSPP", runtime: runtime, mods: engine.capabilities, savesOf: [GamePlatform.psp.id]))
        if let downloaded { set.preparers.append(PSPPreparer(PSPEngineReader(downloaded, turns: turns)) { downloaded.version }) }
        #endif
    }
}

#if os(iOS)
extension DownloadedFramework: PSPSharedEngine {}

extension DownloadedFramework.Source {
    fileprivate static let ppsspp = Self(releases: GitHubReleases(PSPGame.engineRepository, get: GitHubReleases.session), asset: "PPSSPP.xcframework.zip")
}
#endif
#endif
