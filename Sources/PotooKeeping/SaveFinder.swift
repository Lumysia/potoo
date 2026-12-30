import Foundation
import PotooInterface

struct SaveFinder {
    typealias Hash = (URL) throws(Reason) -> String?

    let staging: URL
    let hash: Hash
    var depth = 6

    private struct Part {
        var folder: URL
        var size: URL?
        var sizeRecord: String?
    }

    private struct Candidate {
        var title: TitleID?
        var source: FoundSave.Source
        var player: String?
        var kind = SaveKind.player
        var consoleUser: String?
        var part: Part
    }

    private static let skipped = ["-backups", ".work", "pso_archive", ".replaced-", ".rollback-", ".restoring", ".pending"]
    static let deviceSuffix = "_device"
    private static let accountType: UInt8 = 1
    private static let deviceType: UInt8 = 3

    func find(in source: URL, of title: TitleID?) throws(Reason) -> [FoundSave] {
        var candidates = ryujinx(in: source)
        if candidates.isEmpty { candidates = nxnative(in: source, of: title) }
        if candidates.isEmpty, Self.hasEntries(source) {
            candidates = [Candidate(title: Self.titleNamed(by: source) ?? title, source: .files, part: Part(folder: source))]
        }
        var found: [FoundSave] = []
        for candidate in candidates {
            if let save = try stage(candidate) { found.append(save) }
        }
        return found
    }

    private func nxnative(in source: URL, of title: TitleID?) -> [Candidate] {
        let folders = folders(in: source)
        let consoles = Set(folders.compactMap(DeviceUID.stored))
        return Self.nxnativeBases(folders).flatMap { base -> [Candidate] in
            let console = DeviceUID.stored(in: Self.root(of: base)) ?? (consoles.count == 1 ? consoles.first : nil)
            let named = Self.titleNamed(by: base) ?? title
            let nicknames = UsersRegistry.names(of: base)
            let parent = base.deletingLastPathComponent()
            let prefix = base.lastPathComponent + "_user"
            var slots: [(Int, URL)] = [(1, base)]
            for name in Self.names(in: parent) where name.hasPrefix(prefix) {
                if let slot = Int(name.dropFirst(prefix.count)), slot > 1 { slots.append((slot, parent.appendingPathComponent(name, isDirectory: true))) }
            }
            let device = URL(fileURLWithPath: base.path + Self.deviceSuffix, isDirectory: true)
            let players = slots.filter { Self.hasEntries($0.1) }.sorted { $0.0 < $1.0 }.map { slot, folder in Candidate(title: named, source: .nxnative, player: nicknames[slot], consoleUser: slot == 1 ? console : nil, part: Self.part(folder)) }
            return players + (Self.hasEntries(device) ? [Candidate(title: named, source: .nxnative, kind: .device, consoleUser: console, part: Self.part(device))] : [])
        }
    }

    private static func part(_ folder: URL) -> Part {
        Part(folder: folder, size: SaveCopy.piece(".size", of: folder))
    }

    private static func nxnativeBases(_ folders: [URL]) -> [URL] {
        let alone = folders.compactMap { folder -> URL? in
            guard isInSave(folder), hasEntries(folder), let title = deviceBase(folder.lastPathComponent) else { return nil }
            let base = folder.deletingLastPathComponent().appendingPathComponent(title, isDirectory: true)
            return exists(base) ? nil : base
        }
        return folders.filter(isNxnativeBase) + alone
    }

    private static func deviceBase(_ name: String) -> String? {
        guard name.hasSuffix(deviceSuffix) else { return nil }
        let title = String(name.dropLast(deviceSuffix.count))
        return isTitleID(title) ? title : nil
    }

    private static func root(of base: URL) -> URL {
        (isInSave(base) ? base.deletingLastPathComponent() : base).deletingLastPathComponent()
    }

    private static func isInSave(_ folder: URL) -> Bool {
        folder.deletingLastPathComponent().lastPathComponent == SaveCopy.name
    }

    private static func isNxnativeBase(_ folder: URL) -> Bool {
        let name = folder.lastPathComponent
        guard name == SaveCopy.name || (isTitleID(name) && isInSave(folder)) else { return false }
        let children = names(in: folder)
        return hasEntries(folder) && !children.contains { $0.hasPrefix("ExtraData") || isTitleID($0) || deviceBase($0) != nil }
    }

    private func ryujinx(in source: URL) -> [Candidate] {
        let profiles = folders(in: source).lazy.map { $0.appendingPathComponent("Profiles.json") }.first(where: Self.exists).map(Self.profileNames) ?? [:]
        var accounts: [String: Candidate] = [:]
        var devices: [TitleID: Part] = [:]
        for folder in folders(in: source) {
            guard Self.isHexID(folder.lastPathComponent),
                  let extra = ["ExtraData0", "ExtraData1"].lazy.compactMap({ Self.read(folder.appendingPathComponent($0)) }).first(where: { $0.count >= 0x70 }),
                  let committed = ["0", "_"].lazy.map({ folder.appendingPathComponent($0, isDirectory: true) }).first(where: Self.hasEntries) else { continue }
            let program = Self.integer(extra, at: 0)
            guard program != 0 else { continue }
            let title = TitleID(String(format: "%016llX", program))
            let data = Self.integer(extra, at: 0x58)
            let journal = Self.integer(extra, at: 0x60)
            let record = data > 0 ? "\(data) \(journal)\n" : nil
            let part = Part(folder: committed, sizeRecord: record)
            switch extra[0x20] {
            case Self.accountType:
                let user = String(format: "%016llx%016llx", Self.integer(extra, at: 0x08), Self.integer(extra, at: 0x10))
                accounts["\(title.rawValue)/\(user)"] = Candidate(title: title, source: .ryujinx, player: profiles[user] ?? user, part: part)
            case Self.deviceType:
                devices[title] = part
            default:
                continue
            }
        }
        return accounts.sorted { $0.key < $1.key }.map(\.value)
            + devices.sorted { $0.key.rawValue < $1.key.rawValue }.map { Candidate(title: $0.key, source: .ryujinx, kind: .device, part: $0.value) }
    }

    private func stage(_ candidate: Candidate) throws(Reason) -> FoundSave? {
        let staged = staging.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let save = SaveCopy.save(in: staged)
        let manager = FileManager.default
        var files: [URL] = []
        do {
            try manager.createDirectory(at: staged, withIntermediateDirectories: true)
            try manager.copyItem(at: candidate.part.folder, to: save)
            files = Self.regularFiles(in: save)
            let size = SaveCopy.piece(".size", of: save)
            if let record = candidate.part.sizeRecord {
                try Data(record.utf8).write(to: size)
            } else if let source = candidate.part.size, Self.exists(source) {
                try manager.copyItem(at: source, to: size)
            }
        } catch {
            try? manager.removeItem(at: staged)
            throw Reason(error)
        }
        guard !files.isEmpty, let digest = try hash(save) else {
            try? manager.removeItem(at: staged)
            return nil
        }
        let values = files.compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) }
        return FoundSave(
            title: candidate.title, source: candidate.source, player: candidate.player, kind: candidate.kind, consoleUser: candidate.consoleUser, digest: Digest(digest),
            saved: values.compactMap(\.contentModificationDate).max() ?? Date(),
            bytes: values.reduce(0) { $0 + Int64($1.fileSize ?? 0) }, folder: staged
        )
    }

    private func folders(in root: URL) -> [URL] {
        var found: [URL] = []
        func walk(_ folder: URL, _ level: Int) {
            guard Self.isFolder(folder) else { return }
            found.append(folder)
            guard level < depth else { return }
            for name in Self.names(in: folder) where !name.hasPrefix(".") && !Self.skipped.contains(where: name.contains) {
                walk(folder.appendingPathComponent(name, isDirectory: true), level + 1)
            }
        }
        walk(root, 0)
        return found
    }

    /// Digits after a prefix in capitals (`KITE-0100…`) are the title of another platform's game.
    private static func titleNamed(by folder: URL) -> TitleID? {
        var current = folder
        for _ in 0..<4 {
            let name = current.lastPathComponent
            var digits = "", passed = ""
            for character in name + " " {
                if character.isHexDigit {
                    digits.append(character)
                    continue
                }
                if digits.count == 16, isTitleID(digits) { return endsInPrefix(passed) ? nil : TitleID(digits) }
                passed += digits + String(character)
                digits = ""
            }
            let parent = current.deletingLastPathComponent()
            guard parent.path != current.path else { return nil }
            current = parent
        }
        return nil
    }

    private static func endsInPrefix(_ name: String) -> Bool {
        guard name.last == "-" else { return false }
        return name.dropLast().reversed().prefix { $0.isASCII && ($0.isUppercase || $0.isNumber) }.contains(where: \.isLetter)
    }

    private static func isHexID(_ name: String) -> Bool {
        name.count == 16 && name.allSatisfy(\.isHexDigit)
    }

    private static func isTitleID(_ name: String) -> Bool {
        isHexID(name) && ["01", "04"].contains { name.hasPrefix($0) }
    }

    private static func profileNames(_ file: URL) -> [String: String] {
        guard let data = read(file),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let profiles = object["profiles"] as? [[String: Any]] else { return [:] }
        var names: [String: String] = [:]
        for profile in profiles {
            if let id = profile["user_id"] as? String, let name = profile["name"] as? String { names[id.lowercased()] = name }
        }
        return names
    }

    private static func integer(_ data: Data, at offset: Int) -> UInt64 {
        data.subdata(in: data.startIndex + offset..<data.startIndex + offset + 8).enumerated().reduce(0) { $0 | UInt64($1.element) << (8 * UInt64($1.offset)) }
    }

    private static func read(_ file: URL) -> Data? {
        FileManager.default.contents(atPath: file.path)
    }

    private static func names(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    private static func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    private static func isFolder(_ url: URL) -> Bool {
        var folder: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &folder) && folder.boolValue
    }

    private static func hasEntries(_ folder: URL) -> Bool {
        isFolder(folder) && names(in: folder).contains { $0 != ".DS_Store" }
    }

    private static func regularFiles(in folder: URL) -> [URL] {
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
        return walker.compactMap { $0 as? URL }.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
    }
}
