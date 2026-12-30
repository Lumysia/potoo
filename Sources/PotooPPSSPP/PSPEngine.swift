import Foundation
import PotooGameApps
import PotooInterface
import PotooPSP

/// What the engine is on this device: an app of its own, which may generate code, or a framework in Potoo, which may not.
package enum PSPForm: Sendable {
    case app
    case framework

    package static var here: PSPForm {
        #if os(iOS)
        .framework
        #else
        .app
        #endif
    }
}

package struct PSPEngine: GameAppEngine {
    package let id: EngineID = .ppsspp
    package let minimumOS = OSVersion(26)
    private let form: PSPForm
    /// The framework of an app that brings the engine itself; nil where it only comes with a game.
    private let carried: URL?
    private let signer: (any BundleSigner)?
    private let rooms: PSPRooms

    package init(_ form: PSPForm = .here, carried: URL? = nil, signer: (any BundleSigner)? = nil, rooms: PSPRooms = PSPRooms()) {
        self.form = form
        self.carried = carried
        self.signer = signer
        self.rooms = rooms
    }

    package var capabilities: Set<Capability> {
        var capabilities: Set<Capability> = [.cheats, .resourceMods, .localWireless, .onlineRooms, .sharing]
        if form == .framework { capabilities.formUnion([.inGameOverlay, .guests]) }
        return capabilities
    }

    /// Cheats go by a disc's id, which homebrew has none of its own of.
    package func capabilities(of title: TitleID) -> Set<Capability> {
        PSPCode.disc(of: title) == nil ? capabilities.subtracting([.cheats]) : capabilities
    }

    package func sharedPlay(of build: InstalledBuild) -> SharedPlay? {
        PSPRegions(in: (codeInApp(of: build.folder) == nil ? carried : nil) ?? build.folder)?.sharedPlay(of: build)
    }

    package var outsideSaves: (any OutsideSaves)? { PSPSaves() }

    package var settings: [SettingDefinition] { PSPSettings.all }

    package var liveSettings: Set<SettingID> { PSPSettings.live }

    package func runs(on device: DeviceClass) -> Bool { (device == .mac) == (form == .app) }

    package func codeInApp(of install: URL) -> URL? {
        guard form == .framework else { return nil }
        let brought = install.appendingPathComponent(PSPGame.framework, isDirectory: true)
        guard carried != nil else { return brought }
        guard let signer, FileManager.default.fileExists(atPath: brought.path), signer.blocker(ofBundle: brought) == nil else { return nil }
        return brought
    }

    package func game(in install: URL, title: URL) throws(Reason) -> any GameApp {
        try PSPApp(in: install, title: title, form: form, carried: codeInApp(of: install) == nil ? carried : nil)
    }

    package func home(_ name: String, title: URL) -> any GameAppHome {
        PSPHome(title: title)
    }

    package func onlineServices(in install: URL) -> Set<OnlineService> { [.pspAdhoc] }

    package func join(_ room: GameRoom) throws(Reason) -> any GameAppRoom {
        let lan = PSPLan(address: room.lan.address)
        switch form {
        case .app:
            return PSPRoom(lan: lan, socket: try PSPLanSocket(lan, at: PSPLanSocket.path(for: room.session)))
        case .framework:
            rooms.join(lan)
            return PSPRoom(lan: lan, socket: nil)
        }
    }

    package func saveKinds(in install: URL) -> Set<SaveKind> { [.player] }

    package func caches(title: URL) -> [URL] {
        let home = PSPHome(title: title)
        let players = (try? FileManager.default.contentsOfDirectory(atPath: home.saves.path)) ?? []
        return [home.patched] + players.map { home.memory(of: $0).appendingPathComponent("PSP/SYSTEM/CACHE", isDirectory: true) }
    }
}
