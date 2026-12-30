import Foundation
import PotooInterface
#if ENGINE_NXNATIVE || ENGINE_MACNATIVE || ENGINE_S2ARM || ENGINE_PPSSPP || ENGINE_TRIBESPAD
import PotooKeeping
#endif

public func linkedEngines(at place: EnginePlace) -> EngineSet {
    var set = EngineSet()
    #if ENGINE_NXNATIVE || ENGINE_MACNATIVE || ENGINE_S2ARM || ENGINE_PPSSPP || ENGINE_TRIBESPAD
    var link = EngineLinking(at: place)
    #if ENGINE_NXNATIVE
    link.addNxnative(to: &set)
    #endif
    #if os(macOS) && ENGINE_MACNATIVE
    link.addMacNative(to: &set)
    #endif
    #if os(macOS) && ENGINE_S2ARM
    link.addS2Arm(to: &set)
    #endif
    #if ENGINE_PPSSPP
    link.addPPSSPP(to: &set)
    #endif
    #if os(macOS) && ENGINE_TRIBESPAD
    link.addTribesPad(to: &set)
    #endif
    set.mods = ByPlatform(link.mods)
    if !link.cheats.isEmpty { set.cheats = PlatformCheats(ByPlatform(link.cheats)) }
    #endif
    #if BUILD_HOSTS
    set.usesBuildHosts = true
    #endif
    #if DOWNLOADED_CODE
    set.takesDownloadedCode = true
    #endif
    return set
}

#if ENGINE_NXNATIVE || ENGINE_MACNATIVE || ENGINE_S2ARM || ENGINE_PPSSPP || ENGINE_TRIBESPAD
/// What the engines of one device share while they are put together.
struct EngineLinking {
    let place: EnginePlace
    let folders: EngineFolders
    let saves: KeptSaves
    /// Signs code that comes with a game; nil where none does.
    var signer: (any BundleSigner)?
    var mods: [(GamePlatform, any ModLayout)] = []
    var cheats: [(GamePlatform, any CheatLibrary)] = []

    init(at place: EnginePlace) {
        self.place = place
        folders = EngineFolders(root: place.root.appendingPathComponent("Engine", isDirectory: true), caches: place.caches, screenshots: place.screenshots)
        saves = KeptSaves(places: folders)
    }

    #if os(macOS)
    var keeper: KeeperProgram { KeeperProgram(Bundle.main.bundleURL.appending(path: "Contents/MacOS/potoo-session"), places: folders) }
    #endif
}
#endif
