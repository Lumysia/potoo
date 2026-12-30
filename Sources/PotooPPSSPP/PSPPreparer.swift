import Foundation
import PotooInterface
import PotooParts
import PotooPSP

/// The engine's own way to look into files, wherever it runs.
package protocol PSPFileReader: Sendable {
    /// Puts the file's picture into `art`.
    func read(_ file: URL, art: URL) async throws(Reason) -> PSPFile
    func unpack(_ file: URL, to folder: URL) async throws(Reason)
}

/// Takes PSP games from files on this device, with the engine every game here shares.
package struct PSPPreparer: GamePreparer {
    /// Raised when the parts made of the same files change.
    private static let packing = "files-1"

    package let fileEndings = [PackageFormat.pspDisc, .pspPackage, .pspUpdate].reduce(into: Set<String>()) { $0.formUnion($1.endings) }
    private let reader: any PSPFileReader
    private let version: @Sendable () -> String

    package init(_ reader: any PSPFileReader, version: @escaping @Sendable () -> String) {
        self.reader = reader
        self.version = version
    }

    package var offer: EngineOffer {
        EngineOffer(traits: .ppsspp, versions: [EngineVersion(name: version(), commit: Self.packing)], current: Self.packing)
    }

    package func title(of file: URL) async throws(Reason) -> TitleID? {
        let art = FileManager.default.temporaryDirectory.appendingPathComponent("psp-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: art) }
        return try await reader.read(file, art: art).title
    }

    package func prepare(_ files: [PickedFile], onto installed: InstalledBuild?, in folder: URL) async throws(Reason) -> PreparedGame {
        var read: [PSPPackages.Package] = []
        for (index, file) in files.enumerated() {
            read.append(PSPPackages.Package(file: file.url, about: try await reader.read(file.url, art: Self.art(index, in: folder))))
        }
        guard let first = read.first, let title = first.about.title else { throw Reason.malformed.with(["packages": "\(files.count)"]) }
        let packages = try PSPPackages(read, of: title), before = installed?.contents
        if packages.game == nil, installed == nil { throw Reason.gameFileNeedsGame.with(["file": first.file.lastPathComponent]) }
        let digests = Dictionary(files.map { ($0.url, $0.digest) }) { first, _ in first }
        let base = packages.game.flatMap { digests[$0.file] }, update = packages.update.flatMap { digests[$0.file] }

        var parts = try Self.kept(of: installed, beside: packages)
        if let game = packages.game { parts += try await self.parts(of: game, in: folder) }
        if let update = packages.update { parts.append(try await unpacked(update, as: PSPGame.update, in: folder)) }
        let known = Set(before?.addOns.map(\.digest) ?? [])
        var addOns = before?.addOns ?? [], place = Self.nextAddon(after: parts)
        for addon in packages.addons {
            guard let digest = digests[addon.file], !known.contains(digest) else { continue }
            parts.append(try await unpacked(addon, as: "\(PSPGame.addons)/\(place)", in: folder))
            addOns.append(HostGame.Content(digest: digest, name: LocalizedText(addon.about.names)))
            place += 1
        }

        let version = packages.update?.about.version ?? (before?.update == nil ? packages.game?.about.version : nil) ?? before?.version?.display ?? first.about.version
        let gameBuild = (packages.game ?? packages.update).map { $0.about.gameBuild(of: base, version: version) } ?? installed?.artifact.gameBuild
        guard let gameBuild else { throw Reason.malformed.with(["source": first.file.lastPathComponent]) }
        let art = packages.game.flatMap { game in files.firstIndex { $0.url == game.file } }.map { Self.art($0, in: folder) }
        return PreparedGame(
            title: title, name: LocalizedText(packages.game?.about.names ?? [:]), gameBuild: gameBuild, base: base, update: update ?? before?.update,
            version: PSPFile.number(version), displayVersion: version,
            addOns: addOns,
            covers: art.flatMap { packages.game?.about.covers(in: $0) } ?? [:], banner: art.flatMap { packages.game?.about.banner(in: $0) }, parts: parts
        )
    }

    package func engineData(for parts: [(part: PreparedPart, chunk: Chunk)]) throws(Reason) -> Data {
        try PartList(entries: parts.map { PartList.Entry(path: $0.part.path, chunk: $0.chunk.digest, form: $0.part.isArchive ? .archive : .file) }).engineData()
    }

    private static func art(_ index: Int, in folder: URL) -> URL { folder.appendingPathComponent("art-\(index)", isDirectory: true) }

    /// What the new files leave as it is.
    private static func kept(of installed: InstalledBuild?, beside packages: PSPPackages) throws(Reason) -> [PreparedPart] {
        guard let installed else { return [] }
        let chunks = Dictionary(installed.artifact.chunks.map { ($0.digest, $0) }) { first, _ in first }
        return try PartList(engineData: installed.artifact.engineData).entries.compactMap { entry in
            guard let chunk = chunks[entry.chunk] else { return nil }
            if PSPGame.isFile(entry.path) || entry.path == PSPGame.beside, packages.game != nil { return nil }
            if entry.path == PSPGame.update, packages.update != nil { return nil }
            return PreparedPart(role: chunk.role, source: .installed(chunk), path: entry.path, isArchive: entry.form == .archive)
        }
    }

    private static func nextAddon(after parts: [PreparedPart]) -> Int {
        let taken = parts.compactMap { part in part.path.hasPrefix("\(PSPGame.addons)/") ? Int(part.path.dropFirst(PSPGame.addons.count + 1)) : nil }
        return (taken.max() ?? -1) + 1
    }

    private func parts(of game: PSPPackages.Package, in folder: URL) async throws(Reason) -> [PreparedPart] {
        guard game.about.isPacked else { return [PreparedPart(source: .file(game.file), path: PSPGame.file(ending: game.file.pathExtension.lowercased()))] }
        let files = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try await reader.unpack(game.file, to: files)
        let unpacked = try PSPPackedGame(in: files)
        let itself = PreparedPart(source: .file(unpacked.file), path: PSPGame.file(ending: PSPPackedGame.ending))
        guard let beside = unpacked.beside else { return [itself] }
        return [itself, try archived(beside, as: PSPGame.beside)]
    }

    private func unpacked(_ package: PSPPackages.Package, as path: String, in folder: URL) async throws(Reason) -> PreparedPart {
        let files = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try await reader.unpack(package.file, to: files)
        return try archived(files, as: path)
    }

    private func archived(_ files: URL, as path: String) throws(Reason) -> PreparedPart {
        defer { try? FileManager.default.removeItem(at: files) }
        let archive = files.appendingPathExtension("tar")
        try FolderArchive.write(files, to: archive)
        return PreparedPart(source: .file(archive), path: path, isArchive: true)
    }
}
