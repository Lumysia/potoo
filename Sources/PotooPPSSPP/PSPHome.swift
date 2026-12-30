import Foundation
import PotooGameApps
import PotooInterface
import PotooKeeping
import PotooPSP

/// What a PSP game leaves on this device. Every player has a memory stick of their own.
struct PSPHome: GameAppHome {
    static let shown = "first frame", ended = "ended", failed = "failed: "
    /// What the engine says of a patch that isn't for this disc, or isn't one it can read.
    private static let unfitPatch = ["The patch is for another disc.", "The patch could not be read."]

    let title: URL
    let name = ""
    let firstFrame = Self.shown
    let quitsWhenAsked = true
    let keepsSavesWhole = false

    var saves: URL { title.appendingPathComponent("saves", isDirectory: true) }
    var previous: URL { title.appendingPathComponent("previous", isDirectory: true) }
    var data: URL { title.appendingPathComponent("data", isDirectory: true) }
    var config: URL { title.appendingPathComponent("game.json") }
    var settings: URL { title.appendingPathComponent("settings.json") }
    /// A second memory stick, with copies of the player's saves of other games.
    var others: URL { title.appendingPathComponent("others", isDirectory: true) }
    /// The mod with a patch for the disc, and the disc the engine makes with it.
    private var patch: URL { title.appendingPathComponent("patch", isDirectory: true) }
    var patched: URL { title.appendingPathComponent("patched", isDirectory: true) }
    private var cheats: URL { title.appendingPathComponent("cheats", isDirectory: true) }
    private var textures: URL { title.appendingPathComponent("textures", isDirectory: true) }
    var log: URL { title.appendingPathComponent("game.log") }
    var logs: [URL] { [log] }

    func memory(of user: String) -> URL { saves.appendingPathComponent(user, isDirectory: true) }

    static func saveFolder(of user: String) -> String { "\(user)/PSP/SAVEDATA" }

    func prepare() throws(Reason) {
        do {
            for folder in [saves, data] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
            if FileManager.default.fileExists(atPath: log.path) { try FileManager.default.removeItem(at: log) }
        } catch {
            throw Reason(error)
        }
    }

    func live(_ save: PlayedSave) -> URL? {
        saves.appendingPathComponent(save.folder, isDirectory: true)
    }

    func lay(mods folders: [URL]) throws(Reason) {
        try Self.link(textures, to: folders.first(where: PSPMods.isTexturePack))
        let patches = folders.first { PSPMods.patch(in: $0) != nil }
        try Self.link(patch, to: patches)
        guard patches == nil, FileManager.default.fileExists(atPath: patched.path) else { return }
        do {
            try FileManager.default.removeItem(at: patched)
        } catch {
            throw Reason(error)
        }
    }

    /// The patch for the disc and the ISO to make with it.
    var patching: (patch: URL, disc: URL)? {
        PSPMods.patch(in: patch).map { ($0, patched.appendingPathComponent(PSPGame.file(ending: "iso"))) }
    }

    func refusesMod() -> Bool {
        guard let text = try? String(contentsOf: log, encoding: .utf8) else { return false }
        return text.split(separator: "\n").contains { line in Self.unfitPatch.contains { line == Self.failed + $0 } }
    }

    func lay(cheats folder: URL?, of build: GameBuildID) throws(Reason) { try Self.link(cheats, to: folder) }

    func lay(settings: [SettingID: SettingValue]) throws(Reason) { try PSPSettings.write(settings, to: self.settings) }

    func change(_ setting: SettingID, to value: SettingValue) throws(Reason) { try PSPSettings.change(setting, to: value, in: settings) }

    func looks(for title: TitleID) -> Bool { GamePlatform.psp.has(title) }

    /// A game can keep a changed copy of another's save, so each save comes from its own game first.
    func lay(others saves: [TitleID: URL]) throws(Reason) {
        let manager = FileManager.default, stick = others.appendingPathComponent(PSPSaves.stick, isDirectory: true)
        do {
            if manager.fileExists(atPath: others.path) { try manager.removeItem(at: others) }
        } catch {
            throw Reason(error)
        }
        do {
            var found: [(save: URL, isOwn: Bool)] = []
            for (title, folder) in saves.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
                let disc = PSPCode.disc(of: title)
                for save in PSPSaves.kept(in: folder) { found.append((save, disc.map(save.lastPathComponent.hasPrefix) ?? false)) }
            }
            guard !found.isEmpty else { return }
            try manager.createDirectory(at: stick, withIntermediateDirectories: true)
            for (save, _) in found.filter(\.isOwn) + found.filter({ !$0.isOwn }) {
                let place = stick.appendingPathComponent(save.lastPathComponent, isDirectory: true)
                if !manager.fileExists(atPath: place.path) { try manager.copyItem(at: save, to: place) }
            }
        } catch {
            try? manager.removeItem(at: others)
        }
    }

    /// Shows a player's memory stick what is the same for everyone here: the game's cheats and
    /// textures, and the files that belong to it.
    func plug(_ install: URL, into memory: URL) throws(Reason) {
        let stick = memory.appendingPathComponent("PSP", isDirectory: true)
        try Self.link(stick.appendingPathComponent("Cheats"), to: Self.isLaid(cheats) ? cheats : nil)
        guard let disc = PSPCode.disc(of: TitleID(title.lastPathComponent)) else { return }
        try Self.link(stick.appendingPathComponent("TEXTURES/\(disc)"), to: Self.isLaid(textures) ? textures : nil)
        let extras = install.appendingPathComponent(PSPGame.addons, isDirectory: true)
        let addons = ((try? FileManager.default.contentsOfDirectory(atPath: extras.path)) ?? []).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        try PSPGameFolder(url: stick.appendingPathComponent("GAME/\(disc)", isDirectory: true)).show([install.appendingPathComponent(PSPGame.beside, isDirectory: true)] + addons.map { extras.appendingPathComponent($0, isDirectory: true) } + [install.appendingPathComponent(PSPGame.update, isDirectory: true)])
    }

    private static func isLaid(_ folder: URL) -> Bool { FileManager.default.fileExists(atPath: folder.path) }

    private static func link(_ place: URL, to target: URL?) throws(Reason) {
        let manager = FileManager.default
        do {
            if (try? manager.attributesOfItem(atPath: place.path)) != nil {
                if let target, (try? manager.destinationOfSymbolicLink(atPath: place.path)) == target.path { return }
                try manager.removeItem(at: place)
            }
            guard let target else { return }
            try manager.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
            try manager.createSymbolicLink(atPath: place.path, withDestinationPath: target.path)
        } catch {
            throw Reason(error)
        }
    }

    func refusedSave() -> String? { nil }

    /// Its last line tells that everything is saved and stopped.
    func exit(of pid: Int32) -> ExitRecord? {
        guard let text = try? String(contentsOf: log, encoding: .utf8) else { return nil }
        let lines = text.split(separator: "\n")
        guard lines.contains(where: { $0 == Self.ended }) else { return nil }
        let at = (try? FileManager.default.attributesOfItem(atPath: log.path)[.modificationDate] as? Date) ?? Date()
        return ExitRecord(kind: .exited, status: lines.contains { $0.hasPrefix(Self.failed) } ? 1 : 0, at: at)
    }
}
