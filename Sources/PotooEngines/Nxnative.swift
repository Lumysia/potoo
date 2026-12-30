#if ENGINE_NXNATIVE
import Foundation
import PotooConsole
import PotooInterface
import PotooNxnative
import PotooRoomServer
import PotooSigning
import PotooSystem

extension EngineLinking {
    mutating func addNxnative(to set: inout EngineSet) {
        NxnativeRuntime.prepareProcess()
        let signer = Self.signer(root: place.root)
        self.signer = signer
        #if os(macOS)
        let runtime = NxnativeRuntime(saves: saves, signer: signer, keeper: keeper)
        #else
        let runtime = NxnativeRuntime(saves: saves, signer: signer, history: place.history)
        set.permissions.append(.screenshots)
        #endif
        set.engines.append(EngineDescriptor(id: runtime.engine, name: "nxnative", runtime: runtime, savesOf: [GamePlatform.nintendoSwitch.id]))
        set.platforms.append(.nintendoSwitch)
        set.roomServers.append(EmbeddedRoomServer())
        set.systemFiles = ConsoleSystemFiles(keysFile: LocalHostSettings.consoleKeys(in: place.root), systemFolder: folders.system)
        set.gameSigning = signer.takesCertificates ? signer : nil
        set.amiibo = ConsoleAmiibo(files: place.files, cache: place.caches.appendingPathComponent("amiibo", isDirectory: true))
        mods.append((.nintendoSwitch, ConsoleMods()))
        cheats.append((.nintendoSwitch, ConsoleCheats(files: place.files)))
    }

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
