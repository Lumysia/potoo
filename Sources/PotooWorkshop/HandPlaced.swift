import Foundation
import PotooInterface

/// Something put into a game's mods folder by hand that can't be used, and why.
struct Refused {
    var id: WorkshopEntryID
    var title: TitleID
    var file: URL
    var stamp: String
    var found: Date
    var problem: Reason
    var isFolder: Bool
    var isShown: Bool

    var item: WorkshopItem {
        let entry = WorkshopEntry(id: id, parts: [], name: LocalizedText(["en": file.lastPathComponent]), games: [title], published: found)
        return WorkshopItem(entry: entry, onDevice: true, problem: problem)
    }
}

extension WorkshopModule {
    /// Looks at the mods folder at every signal, until cancelled.
    public func follow(_ signals: AsyncStream<Void>) async {
        await look()
        for await _ in signals { await look() }
    }

    public func look() async {
        if let looking { return await looking.value }
        let task = Task { await lookUntilSettled() }
        looking = task
        await task.value
    }

    private func lookUntilSettled() async {
        defer { looking = nil }
        if settled == nil { putBackInterrupted() }
        var seen = Self.stamp(of: folder)
        while seen != settled {
            try? await Task.sleep(for: settling)
            let now = Self.stamp(of: folder)
            guard now == seen else {
                seen = now
                continue
            }
            settled = now
            takeIn()
            rememberNames()
            hub.send(.folder)
            seen = Self.stamp(of: folder)
        }
    }

    private func takeIn() {
        var refused: [String: Refused] = [:]
        for title in titles where folder(of: title).lastPathComponent == title.rawValue {
            for item in Self.children(of: folder(of: title)) {
                let earlier = self.refused[item.url.path]
                let stamp = item.isFolder ? "" : Self.stamp(ofFile: item.url)
                if !item.isFolder, let earlier, earlier.stamp == stamp {
                    refused[item.url.path] = earlier
                    continue
                }
                do throws(Reason) {
                    try item.isFolder ? takeIn(folder: item.url, of: title) : takeIn(file: item.url, of: title)
                } catch {
                    Log("workshop").problem("phase=take-in title=\(title) reason=\(error.logged)")
                    refused[item.url.path] = Refused(
                        id: earlier?.id ?? .random(), title: title, file: item.url, stamp: stamp, found: earlier?.found ?? Date(),
                        problem: error, isFolder: item.isFolder, isShown: item.isFolder || ModSource.looksLikeArchive(item.url)
                    )
                }
            }
        }
        self.refused = refused
    }

    private func takeIn(folder: URL, of title: TitleID) throws(Reason) {
        guard layout(of: title).contents(of: folder).parts.isEmpty else { return }
        let found = layout(of: title).mods(in: folder)
        guard !found.isEmpty, !found.contains(where: { $0.folder.standardizedFileURL.path == folder.standardizedFileURL.path }) else { return }
        try Self.check(found, for: title)
        try replace(folder, of: title) { layout(of: title).mods(in: $0) }
    }

    private func takeIn(file: URL, of title: TitleID) throws(Reason) {
        guard ModSource.isArchive(file) || !ModSource.looksLikeArchive(file) else { throw .archiveUnreadable }
        let opened = try ModSource(file, scratch: scratch)
        defer { opened.discard() }
        let found = layout(of: title).mods(in: opened.folder)
        try Self.check(found, for: title)
        try replace(file, of: title) { _ in found }
    }

    /// Puts the mods an item holds in its place. The item waits under a hidden name meanwhile,
    /// since a mod inside it may take its name, and goes back if they can't be placed.
    private func replace(_ item: URL, of title: TitleID, with mods: (URL) -> [FoundMod]) throws(Reason) {
        let holder = folder(of: title).appendingPathComponent(Self.takingPrefix + UUID().uuidString, isDirectory: true)
        let aside = holder.appendingPathComponent(item.lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: holder, withIntermediateDirectories: false)
            try FileManager.default.moveItem(at: item, to: aside)
        } catch {
            try? FileManager.default.removeItem(at: holder)
            throw Reason(error)
        }
        do throws(Reason) {
            for mod in mods(aside) { _ = try place(mod, of: title) }
        } catch {
            putBack(holder)
            throw error
        }
        do {
            try trash(aside)
            try FileManager.default.removeItem(at: holder)
        } catch {
            Log("workshop").problem("phase=trash title=\(title) reason=\(Reason(error).logged)")
            keep(holder)
        }
    }

    private func putBackInterrupted() {
        for title in titles {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder(of: title).path)) ?? []
            for name in names where name.hasPrefix(Self.takingPrefix) {
                putBack(folder(of: title).appendingPathComponent(name, isDirectory: true))
            }
        }
    }

    private func putBack(_ holder: URL) {
        do {
            for name in try FileManager.default.contentsOfDirectory(atPath: holder.path) {
                try FileManager.default.moveItem(at: holder.appendingPathComponent(name), to: holder.deletingLastPathComponent().appendingPathComponent(name))
            }
            try FileManager.default.removeItem(at: holder)
        } catch {
            keep(holder)
        }
    }

    private func keep(_ holder: URL) {
        let name = holder.lastPathComponent.replacingOccurrences(of: Self.takingPrefix, with: ".added-")
        try? FileManager.default.moveItem(at: holder, to: holder.deletingLastPathComponent().appendingPathComponent(name))
    }

    private func rememberNames() {
        var now: [String: ModIdentity] = [:]
        for mod in mods(of: nil) {
            now[Self.key(mod.folder)] = ModIdentity(id: mod.identity.id, added: mod.identity.added, author: mod.identity.author)
        }
        guard now != names else { return }
        names = now
        try? JSONEncoder().encode(now).write(to: folder.appendingPathComponent(Self.namesFile), options: .atomic)
    }

    static func key(_ mod: URL) -> String {
        "\(mod.deletingLastPathComponent().lastPathComponent)/\(mod.lastPathComponent)"
    }

    static let namesFile = ".potoo-names.json"
    private static let takingPrefix = ".taking-"

    private static func children(of folder: URL) -> [(url: URL, isFolder: Bool)] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])) ?? []
        return urls.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { url in
            let values = try? url.resourceValues(forKeys: keys)
            if values?.isDirectory == true { return (url, true) }
            return values?.isRegularFile == true ? (url, false) : nil
        }
    }

    private static func stamp(ofFile url: URL) -> String {
        let values = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        return "\(values?.fileSize ?? -1)\t\(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)"
    }

    private static func stamp(of folder: URL) -> Set<String> {
        var lines: Set<String> = []
        for child in children(of: folder) {
            lines.insert(child.isFolder ? child.url.path : "\(child.url.path)\t\(stamp(ofFile: child.url))")
            if child.isFolder { lines.formUnion(stamp(of: child.url)) }
        }
        return lines
    }

    /// Moves a file to the system's Trash, so whatever the import left out of it can be got back.
    public static func moveToTrash(_ item: URL) throws {
        #if canImport(Darwin)
        try FileManager.default.trashItem(at: item, resultingItemURL: nil)
        #else
        throw Reason.unsupported
        #endif
    }
}
