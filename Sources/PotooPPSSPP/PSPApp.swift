import Foundation
import PotooGameApps
import PotooInterface
import PotooKeeping
import PotooPSP

/// A PSP game and the engine that plays it, as they lie in the game's folder.
struct PSPApp: GameApp {
    /// What the engine reads when it starts.
    struct Config: Codable, Hashable {
        var game: String
        var assets: String
        var memory: String
        /// Where the player's saves of other games lie.
        var others: String?
        var patch: String?
        /// The disc the engine makes with the patch.
        var patched: String?
        var data: String
        var settings: String
        var name: String
        var language: String
        var layer = true
        var jit: Bool
        /// The console's own address in the room, and who finds the others in it.
        var mac: String?
        var groupServer: String?
        /// Where the engine's own process finds the room's network.
        var lan: String?
    }

    private let place: PSPHome
    private let install: URL
    private let file: String
    private let form: PSPForm
    private let shared: URL?

    init(in install: URL, title: URL, form: PSPForm, shared: URL?) throws(Reason) {
        place = PSPHome(title: title)
        self.install = install
        self.form = form
        self.shared = shared
        let names = (try? FileManager.default.contentsOfDirectory(atPath: install.path)) ?? []
        guard let file = names.first(where: { PSPGame.isFile($0) }) else { throw Reason.notInstalled.with(["missing": "game"]) }
        self.file = file
        guard shared != nil || FileManager.default.fileExists(atPath: program.path) else { throw Reason.damagedFile.with(["missing": "launcher"]) }
    }

    var home: any GameAppHome { place }

    private var program: URL {
        switch form {
        case .app: install.appendingPathComponent(PSPGame.app).appendingPathComponent("Contents/MacOS/PPSSPP")
        case .framework: (shared ?? install.appendingPathComponent(PSPGame.framework)).appendingPathComponent("PPSSPP")
        }
    }

    private var assets: URL { (shared ?? install).appendingPathComponent(PSPGame.assets) }

    func canKeep(_ kinds: Set<SaveKind>) -> Bool { kinds == [.player] }

    func saveFolder(of part: SavePart, kinds: Set<SaveKind>, user: String) -> String { PSPHome.saveFolder(of: user) }

    func launch(_ players: [GamePlayer], in room: GameRoom?, inheriting environment: [String: String]) throws(Reason) -> GameLaunch {
        guard let player = players.first(where: \.isPlaying) else { throw Reason.unexpected.with(["missing": "user"]) }
        let memory = place.memory(of: player.id), patching = place.patching
        let config = Config(
            game: install.appendingPathComponent(file).path,
            assets: assets.path,
            memory: memory.path,
            others: FileManager.default.fileExists(atPath: place.others.path) ? place.others.path : nil,
            patch: patching?.patch.path,
            patched: patching?.disc.path,
            data: place.data.path,
            settings: place.settings.path,
            name: player.name,
            language: Locale.preferredLanguages.first ?? "en",
            jit: form == .app,
            mac: room.map { PSPNetworkAddress(of: $0.lan.address).description },
            groupServer: room?.lan.server?.description,
            lan: form == .app ? room.map { PSPLanSocket.path(for: $0.session) } : nil
        )
        do {
            try FileManager.default.createDirectory(at: memory, withIntermediateDirectories: true)
            try place.plug(install, into: memory)
            try Wire.encode(config).write(to: place.config, options: .atomic)
        } catch {
            throw Reason(error)
        }
        return GameLaunch(program: program, arguments: [place.config.path], environment: environment, output: place.log)
    }
}
