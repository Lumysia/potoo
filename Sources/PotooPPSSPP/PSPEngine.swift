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
    /// The framework of an app that brings the engine itself; nil where it comes with each game.
    private let carried: URL?
    private let rooms: PSPRooms

    package init(_ form: PSPForm = .here, carried: URL? = nil, rooms: PSPRooms = PSPRooms()) {
        self.form = form
        self.carried = carried
        self.rooms = rooms
    }

    package var capabilities: Set<Capability> {
        var capabilities: Set<Capability> = [.cheats, .resourceMods, .localWireless, .onlineRooms]
        capabilities.insert(form == .framework ? .inGameOverlay : .sharing)
        return capabilities
    }

    package var outsideSaves: (any OutsideSaves)? { PSPSaves() }

    package var settings: [SettingDefinition] { PSPSettings.all }

    package var liveSettings: Set<SettingID> { PSPSettings.live }

    package func runs(on device: DeviceClass) -> Bool { (device == .mac) == (form == .app) }

    package func codeInApp(of install: URL) -> URL? {
        form == .framework && carried == nil ? install.appendingPathComponent(PSPGame.framework, isDirectory: true) : nil
    }

    package func game(in install: URL, title: URL) throws(Reason) -> any GameApp {
        try PSPApp(in: install, title: title, form: form, carried: carried)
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
        return players.map { home.memory(of: $0).appendingPathComponent("PSP/SYSTEM/CACHE", isDirectory: true) }
    }
}
