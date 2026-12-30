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
    /// Nil where the engine only comes with a game.
    private let shared: (any PSPSharedEngine)?
    private let signer: (any BundleSigner)?
    private let rooms: PSPRooms

    package init(_ form: PSPForm = .here, shared: (any PSPSharedEngine)? = nil, signer: (any BundleSigner)? = nil, rooms: PSPRooms = PSPRooms()) {
        self.form = form
        self.shared = shared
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
        PSPRegions(in: sharedFramework(for: build.folder) ?? build.folder)?.sharedPlay(of: build)
    }

    package var outsideSaves: (any OutsideSaves)? { PSPSaves() }

    package var settings: [SettingDefinition] { PSPSettings.all }

    package var liveSettings: Set<SettingID> { PSPSettings.live }

    package func runs(on device: DeviceClass) -> Bool { (device == .mac) == (form == .app) }

    /// The shared framework, if a game in `install` plays with it. One that came with the game goes first where the
    /// device can run it.
    private func sharedFramework(for install: URL) -> URL? {
        guard form == .framework, let shared else { return nil }
        let brought = Self.brought(to: install)
        return signer != nil && FileManager.default.fileExists(atPath: brought.path) && signer?.blocker(ofBundle: brought) == nil ? nil : shared.framework
    }

    private static func brought(to install: URL) -> URL { install.appendingPathComponent(PSPGame.framework, isDirectory: true) }

    package func codeInApp(of install: URL) -> URL? {
        guard form == .framework else { return nil }
        guard let framework = sharedFramework(for: install) else { return Self.brought(to: install) }
        return shared?.isSignedHere == true ? framework : nil
    }

    package func ready(for install: URL) async throws(Reason) {
        guard sharedFramework(for: install) != nil else { return }
        _ = try await shared?.ready()
    }

    package func game(in install: URL, title: URL) throws(Reason) -> any GameApp {
        try PSPApp(in: install, title: title, form: form, shared: sharedFramework(for: install))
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
