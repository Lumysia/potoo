#if ENGINE_NXNATIVE
import Foundation
import PotooConsole
import PotooInterface
import PotooKeeping
import PotooNxnative
import PotooRoomServer
import PotooSigning
import PotooSystem
#if ENGINE_MACNATIVE || ENGINE_S2ARM || ENGINE_PPSSPP
import PotooGameApps
#endif
#if ENGINE_MACNATIVE
import PotooMacNative
#endif
#if ENGINE_PPSSPP
import PotooPPSSPP
import PotooPSP
#endif
#if ENGINE_S2ARM
import PotooS2Arm
#endif

extension EngineSet {
    static func nxnative(at place: EnginePlace) -> EngineSet {
        NxnativeRuntime.prepareProcess()
        let places = EngineFolders(root: place.root.appendingPathComponent("Engine", isDirectory: true), caches: place.caches, screenshots: place.screenshots)
        let saves = KeptSaves(places: places), signer = signer(root: place.root)
        #if os(macOS)
        let keeper = KeeperProgram(Bundle.main.bundleURL.appending(path: "Contents/MacOS/potoo-session"), places: places)
        let runtime = NxnativeRuntime(saves: saves, signer: signer, keeper: keeper)
        let beside = gameApps(screenshots: place.screenshots).map { EngineDescriptor(id: $0.engine.id, name: $0.name, runtime: GameAppRuntime($0.engine, places: places, saves: saves, keeper: keeper, launcher: ChildGames()), mods: $0.engine.capabilities, savesOf: $0.savesOf) }
        #else
        let runtime = NxnativeRuntime(saves: saves, signer: signer, history: place.history)
        var beside: [EngineDescriptor] = []
        #if ENGINE_PPSSPP
        beside.append(ppsspp(places: places, saves: saves, signer: signer, history: place.history))
        #endif
        #endif
        var platforms: [GamePlatform] = [.nintendoSwitch]
        var roomServers: [any RoomServer] = [EmbeddedRoomServer()]
        var mods: [(GamePlatform, any ModLayout)] = [(.nintendoSwitch, ConsoleMods())]
        var cheats: [(GamePlatform, any CheatLibrary)] = [(.nintendoSwitch, ConsoleCheats(files: place.files))]
        #if ENGINE_PPSSPP
        platforms.append(.psp)
        roomServers.append(PSPGroupServer())
        mods.append((.psp, PSPMods()))
        cheats.append((.psp, PSPCheats(files: place.files)))
        #endif
        return EngineSet(
            engines: [EngineDescriptor(id: runtime.engine, name: "nxnative", runtime: runtime, savesOf: [GamePlatform.nintendoSwitch.id])] + beside,
            platforms: platforms,
            roomServers: roomServers,
            mods: ByPlatform(mods),
            systemFiles: ConsoleSystemFiles(keysFile: LocalHostSettings.consoleKeys(in: place.root), systemFolder: places.system),
            gameSigning: signer.takesCertificates ? signer : nil,
            cheats: PlatformCheats(ByPlatform(cheats)),
            amiibo: ConsoleAmiibo(files: place.files, cache: place.caches.appendingPathComponent("amiibo", isDirectory: true))
        )
    }

    #if os(macOS)
    private static func gameApps(screenshots: URL?) -> [(engine: any GameAppEngine, name: String, savesOf: Set<GamePlatformID>)] {
        var apps: [(engine: any GameAppEngine, name: String, savesOf: Set<GamePlatformID>)] = []
        #if ENGINE_MACNATIVE
        apps.append((MacNativeEngine(screenshots: screenshots), "MacNativeGames", []))
        #endif
        #if ENGINE_S2ARM
        apps.append((S2ArmEngine(), "S2Arm", []))
        #endif
        #if ENGINE_PPSSPP
        apps.append((PSPEngine(), "PPSSPP", [GamePlatform.psp.id]))
        #endif
        return apps
    }
    #elseif ENGINE_PPSSPP
    private static func ppsspp(places: EngineFolders, saves: any SharedSaves, signer: DeviceSigner, history: any SaveHistoryWriter) -> EngineDescriptor {
        let rooms = PSPRooms(), engine = PSPEngine(rooms: rooms), launcher = PSPGames(rooms)
        let keeper = KeptHere(SessionKeeping(GameKeeper(engine, places: places, saves: saves), saves: saves, history: history, launcher: launcher))
        let runtime = GameAppRuntime(engine, places: places, saves: saves, keeper: keeper, launcher: launcher, signer: signer)
        return EngineDescriptor(id: engine.id, name: "PPSSPP", runtime: runtime, mods: engine.capabilities, savesOf: [GamePlatform.psp.id])
    }
    #endif

    private static func signer(root: URL) -> DeviceSigner {
        #if os(iOS) && !targetEnvironment(simulator)
        let isRequired = true
        #else
        let isRequired = false
        #endif
        let signer = DeviceSigner(isRequired: isRequired, app: .running, vault: KeychainVault(service: KeychainLeftovers.signing))
        do throws(Reason) {
            if try signer.takeDelivered(from: root.appendingPathComponent("Signing", isDirectory: true)) {
                Log("signing").note("certificate=imported")
            }
        } catch {
            Log("signing").problem("certificate=refused reason=\(error.logged)")
        }
        return signer
    }
}
#endif
