import Foundation

enum BaseSource: String, Codable, Hashable, Sendable {
    case gameOverride
    case globalRoot
    case libraryFolder
    case usual
    case lastPlayed
    case iosGameFolder
}

struct SaveBase: Hashable, Sendable {
    var url: URL
    var source: BaseSource
}

struct LocalSlot: Sendable {
    var slot: Int
    var folders: LocalSaveFolders
    var fingerprint: SaveFingerprint
    var baseline: String?
    var nickname: String?
    var backups: [KeptBackup]
    var siblings: [SaveSibling]
    var folderPaths: [String]

    var hasContent: Bool { !fingerprint.isEmpty || !backups.isEmpty }
}

struct BaseScan: Sendable {
    var base: SaveBase
    var slots: [LocalSlot]
    var replacedCopies: [String]

    var hasSave: Bool { slots.contains { !$0.fingerprint.isEmpty } }
}

struct TitleScan: Sendable {
    var title: String
    var bases: [BaseScan]
    var lastPlayedRecord: String?

    var primary: BaseScan? {
        if let record = lastPlayedRecord, let named = bases.first(where: { $0.base.url.path == record && $0.hasSave }) { return named }
        return bases.first(where: \.hasSave)
    }
}

final class NoteLog {
    private(set) var notes: [PlanNote] = []

    func add(_ path: String, _ message: String) { notes.append(PlanNote(path: path, message: message)) }

    func add(_ more: [PlanNote]) { notes.append(contentsOf: more) }
}

struct DeviceSaveScanner {
    let snapshot: Snapshot
    let files: DeviceFiles
    let preferences: DevicePreferences
    let library: OldLibrary
    let log: NoteLog

    static let slots = 1...PlayerProfiles.maxSlot
    static let libraryMarker = ".nx2apple-library"

    func scan() -> [TitleScan] {
        titles().compactMap { title in
            let bases = files.device.kind.isMac ? macBases(of: title) : [SaveBase(url: files.iosGameFolder(title).appendingPathComponent("save"), source: .iosGameFolder)]
            let scans = bases.map(scan)
            guard scans.contains(where: { !$0.slots.isEmpty }) else { return nil }
            return TitleScan(title: title, bases: scans, lastPlayedRecord: files.device.kind.isMac ? lastPlayedRecord(title) : nil)
        }
    }

    private func titles() -> [String] {
        var found = Set<String>()
        if files.device.kind.isMac {
            found.formUnion(Files.names(in: files.macSupport("nxnative")).filter(TitleIDs.isValid).map(TitleIDs.normalized))
            found.formUnion(library.games.map(\.titleID).filter(TitleIDs.isValid))
            found.formUnion(preferences.app.keys.filter { $0.hasPrefix("saves.game.") }.map { TitleIDs.normalized(String($0.dropFirst("saves.game.".count))) }.filter(TitleIDs.isValid))
            if let root = globalRoot() { found.formUnion(Files.names(in: files.mac(absolute: root)).filter(TitleIDs.isValid).map(TitleIDs.normalized)) }
            for folder in libraryFolders() { found.formUnion(Files.names(in: files.mac(absolute: folder + "/save")).filter(TitleIDs.isValid).map(TitleIDs.normalized)) }
        } else {
            found.formUnion(Files.names(in: files.documents.appendingPathComponent("games")).filter(TitleIDs.isValid).map(TitleIDs.normalized))
        }
        return found.sorted()
    }

    private func globalRoot() -> String? {
        preferences.app["saves.global"]?.decodedJSON?.dictionary?["saveRoot"]?.string.flatMap { $0.isEmpty ? nil : $0 }
    }

    private func libraryFolders() -> [String] {
        let parents = library.games.flatMap(\.appPaths).map { URL(fileURLWithPath: $0).deletingLastPathComponent().path }
        var seen = Set<String>()
        return (library.folders + parents).filter { Files.exists(files.mac(absolute: $0 + "/" + Self.libraryMarker)) && seen.insert($0).inserted }
    }

    private func lastPlayedRecord(_ title: String) -> String? {
        Files.text(files.macGameFolder(title).appendingPathComponent("save-location"))?.split(whereSeparator: \.isNewline).first.map { String($0).trimmingSlashes }
    }

    func missingVolumes() -> [String: [String]] {
        guard files.device.kind.isMac else { return [:] }
        var missing: [String: Set<String>] = [:]
        func check(_ path: String, _ title: String?) {
            guard let volume = SaveVolumes.volume(of: path), !Files.isDirectory(files.mac(absolute: volume)) else { return }
            missing[volume, default: []].formUnion(title.map { [$0] } ?? [])
        }
        let named = library.folders + library.games.flatMap(\.appPaths).map { URL(fileURLWithPath: $0).deletingLastPathComponent().path }
        for folder in named { check(folder, nil) }
        for title in titles() { for path in macBasePaths(of: title) { check(path.path, title) } }
        return missing.mapValues { $0.sorted() }
    }

    private func macBases(of title: String) -> [SaveBase] {
        macBasePaths(of: title).map { SaveBase(url: files.mac(absolute: $0.path), source: $0.source) }
    }

    private func macBasePaths(of title: String) -> [(path: String, source: BaseSource)] {
        var paths: [(path: String, source: BaseSource)] = []
        func add(_ path: String, _ source: BaseSource) {
            let clean = path.trimmingSlashes
            if !clean.isEmpty, !paths.contains(where: { files.mac(absolute: $0.path).path == files.mac(absolute: clean).path }) { paths.append((clean, source)) }
        }
        let override = preferences.app["saves.game.\(title)"]?.decodedJSON?.dictionary?["saveFolder"]?.string
        if let override { add(override, .gameOverride) }
        if let root = globalRoot() { add(root + "/" + title + "/save", .globalRoot) }
        for folder in libraryFolders() { add(folder + "/save/" + title, .libraryFolder) }
        add(files.macHome + "/Library/Application Support/nxnative/" + files.macGameFolder(title).lastPathComponent + "/save", .usual)
        if let record = lastPlayedRecord(title) { add(record, .lastPlayed) }
        return paths
    }

    private func scan(_ base: SaveBase) -> BaseScan {
        let registry = UsersRegistry.read(URL(fileURLWithPath: base.url.path + ".users"))
        let slots = Self.slots.compactMap { slot -> LocalSlot? in
            let slotBase = slot == 1 ? base.url : URL(fileURLWithPath: base.url.path + "_user\(slot)")
            let folders = LocalSaveFolders(base: slotBase, includesDeviceSave: slot == 1)
            let fingerprint: SaveFingerprint
            do { fingerprint = try SavePacker.fingerprint(of: folders) } catch {
                log.add(snapshot.relative(slotBase), "the save could not be read: \(error)")
                return nil
            }
            let backups = backups(of: slotBase, slot: slot)
            noteInterruptedWork(around: slotBase)
            guard !fingerprint.isEmpty || !backups.isEmpty else { return nil }
            var siblings: [SaveSibling] = []
            func sibling(_ kind: SaveSibling.Kind, _ url: URL?) {
                if let url, Files.exists(url) { siblings.append(SaveSibling(kind: kind, path: snapshot.relative(url))) }
            }
            sibling(.deviceSave, folders.device)
            for record in folders.sizeRecords { sibling(.sizeRecord, record) }
            sibling(.usersRegistry, URL(fileURLWithPath: base.url.path + ".users"))
            let syncFile = URL(fileURLWithPath: slotBase.path + ".sync")
            return LocalSlot(
                slot: slot, folders: folders, fingerprint: fingerprint,
                baseline: SaveDecision.baseline(from: Files.text(syncFile)), nickname: registry?.nicknames[slot],
                backups: backups, siblings: siblings, folderPaths: folders.folders.filter(Files.exists).map(snapshot.relative)
            )
        }
        return BaseScan(base: base, slots: slots, replacedCopies: replacedCopies(of: base.url))
    }

    private func noteInterruptedWork(around slotBase: URL) {
        let pull = URL(fileURLWithPath: slotBase.path + ".pull")
        if Files.exists(pull) { log.add(snapshot.relative(pull), "an interrupted cloud pull: the old app puts this save back the next time the game starts, so the save beside it may be half replaced") }
        let parent = slotBase.deletingLastPathComponent()
        for name in Files.names(in: parent) where name.hasPrefix(slotBase.lastPathComponent + ".rollback-") {
            log.add(snapshot.relative(parent.appendingPathComponent(name)), "a rollback folder left by a failed save swap; it can hold the only copy of the older save")
        }
    }

    private func backups(of slotBase: URL, slot: Int) -> [KeptBackup] {
        let folder = URL(fileURLWithPath: slotBase.path + "-backups")
        return Files.names(in: folder).compactMap { name in
            let url = folder.appendingPathComponent(name)
            guard Files.isDirectory(url) else { return nil }
            let side = name.count > 20 ? String(name.dropFirst(20)) : name
            return KeptBackup(device: files.device.id, slot: slot, path: snapshot.relative(url), side: side, hasDeviceSave: Files.isDirectory(url.appendingPathComponent("save_device")))
        }
    }

    private func replacedCopies(of base: URL) -> [String] {
        let parent = base.deletingLastPathComponent()
        let prefix = base.lastPathComponent + ".replaced-"
        return Files.names(in: parent).filter { $0.hasPrefix(prefix) }.map { snapshot.relative(parent.appendingPathComponent($0)) }
    }
}

extension String {
    var trimmingSlashes: String {
        var text = self.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.count > 1 && text.hasSuffix("/") { text.removeLast() }
        return text
    }
}

struct UsersRegistry: Sendable {
    var mask: UInt32
    var nicknames: [Int: String]

    static func read(_ url: URL) -> UsersRegistry? {
        guard let text = Files.text(url) else { return nil }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true).map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "\r")) }
        guard let header = lines.first else { return nil }
        let parts = header.split(whereSeparator: { $0 == " " || $0 == "\t" })
        guard parts.count == 2, ["nxnative-users-1", "nxnative-users-2"].contains(String(parts[0])), let mask = UInt32(parts[1], radix: 16) else { return nil }
        var nicknames: [Int: String] = [:]
        for line in lines.dropFirst() where line.hasPrefix("name ") {
            let rest = line.dropFirst(5)
            guard let space = rest.firstIndex(of: " "), let slot = Int(rest[rest.startIndex..<space]), (1...PlayerProfiles.maxSlot).contains(slot) else { continue }
            nicknames[slot] = String(rest[rest.index(after: space)...])
        }
        return UsersRegistry(mask: mask, nicknames: nicknames)
    }
}
