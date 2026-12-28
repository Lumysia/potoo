import Foundation
import PotooInterface

/// How one start of a game takes the mods on it: which of their code the build carries, and
/// what the ones that can run ask of the engine.
struct ModStart {
    struct Plugin {
        var entry: WorkshopEntryID
        var name: String
    }

    var overlays: [LaunchOverlay]
    var plugins: [Plugin] = []
    var needs = ModNeeds()
    var lanMod: String?
    var pluginsOff = false
    var notInBuild: [WorkshopEntryID] = []

    /// `prepared` is a Mac build, which loads the plugins it is given at launch. Elsewhere they
    /// are built into the game and start together, so one that no mod asks for turns all off.
    static func read(_ overlays: [LaunchOverlay], build: URL, prepared: Bool) -> ModStart {
        var start = ModStart(overlays: overlays)
        var seen: [WorkshopEntryID] = []
        for overlay in overlays where !seen.contains(overlay.entry) {
            seen.append(overlay.entry)
        }
        func isCarried(_ entry: WorkshopEntryID) -> Bool {
            overlays.allSatisfy { $0.entry != entry || $0.role != .codePlugins || carries($0.location, in: build, prepared: prepared) }
        }
        if !prepared {
            let asked = overlays.filter { $0.role == .codePlugins && isCarried($0.entry) }.map(\.location.lastPathComponent)
            let built = (try? FileManager.default.contentsOfDirectory(atPath: build.appendingPathComponent(ModCode.folder).path)) ?? []
            start.pluginsOff = built.contains { ModCode.isPlugin($0) && !asked.contains($0) }
        }
        for entry in seen {
            let own = overlays.filter { $0.entry == entry }
            let code = own.filter { $0.role == .codePlugins }
            guard isCarried(entry), code.isEmpty || !start.pluginsOff else {
                start.notInBuild.append(entry)
                continue
            }
            start.plugins += code.map { Plugin(entry: entry, name: $0.location.lastPathComponent) }
            guard let overlay = own.first, let needs = overlay.needs else { continue }
            if needs.wantsLAN {
                start.needs.wantsLAN = true
                start.lanMod = start.lanMod ?? name(of: overlay)
                start.needs.lanTunnels += needs.lanTunnels.filter { !start.needs.lanTunnels.contains($0) }
            }
            start.needs.keepsRunning = start.needs.keepsRunning || needs.keepsRunning
            start.needs.needsStorageCard = start.needs.needsStorageCard || needs.needsStorageCard || !needs.holdsSaveWhile.isEmpty
            start.needs.holdsSaveWhile += needs.holdsSaveWhile.filter { !start.needs.holdsSaveWhile.contains($0) }
        }
        start.plugins.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return start
    }

    /// Lays the mods with code out as the engine reads them, each beside its prepared code. A
    /// mod's own folder is never listed for one, so nothing prepared elsewhere is loaded.
    mutating func lay(build: URL, in session: URL) throws(Reason) {
        let coded = overlays.filter { $0.role == .codePlugins }
        guard !coded.isEmpty else { return }
        var folders: [LaunchOverlay] = []
        var files = overlays.filter { $0.role == .gameFiles && !coded.map(\.entry).contains($0.entry) }
        var taken: Set<WorkshopEntryID> = []
        let manager = FileManager.default
        func lay(_ folder: String, entry: WorkshopEntryID, code: URL?) throws {
            let mod = session.appendingPathComponent(ModCode.folder, isDirectory: true).appendingPathComponent(folder, isDirectory: true)
            try manager.createDirectory(at: mod, withIntermediateDirectories: true)
            if let code { try manager.createSymbolicLink(at: mod.appendingPathComponent("exefs"), withDestinationURL: code) }
            let romfs = mod.appendingPathComponent("romfs", isDirectory: true)
            let own = overlays.first { $0.role == .gameFiles && $0.entry == entry }?.location
            if let own, taken.insert(entry).inserted {
                try manager.createSymbolicLink(at: romfs, withDestinationURL: own)
            } else {
                try manager.createDirectory(at: romfs, withIntermediateDirectories: true)
            }
            folders.append(LaunchOverlay(entry: entry, role: .gameFiles, location: romfs))
        }
        do {
            for plugin in plugins {
                try lay(plugin.name, entry: plugin.entry, code: build.appendingPathComponent("\(ModCode.folder)/\(plugin.name)/exefs", isDirectory: true))
            }
            for entry in notInBuild where coded.contains(where: { $0.entry == entry }) && overlays.contains(where: { $0.role == .gameFiles && $0.entry == entry }) {
                try lay("files-\(entry.rawValue)", entry: entry, code: nil)
            }
        } catch {
            throw Reason(error)
        }
        files.insert(contentsOf: folders, at: 0)
        overlays = files + overlays.filter { $0.role != .gameFiles && $0.role != .codePlugins }
    }

    private static func carries(_ plugin: URL, in build: URL, prepared: Bool) -> Bool {
        let name = plugin.lastPathComponent
        let folder = build.appendingPathComponent("\(ModCode.folder)/\(name)/exefs", isDirectory: true)
        return FileManager.default.contentsEqual(atPath: folder.appendingPathComponent(name).path, andPath: plugin.path)
            && (!prepared || FileManager.default.fileExists(atPath: folder.appendingPathComponent("nxnative/\(name).patched.bin").path))
    }

    private static func name(of overlay: LaunchOverlay) -> String {
        let folder = overlay.location.deletingLastPathComponent()
        return overlay.role == .codePlugins ? folder.deletingLastPathComponent().lastPathComponent : folder.lastPathComponent
    }
}
