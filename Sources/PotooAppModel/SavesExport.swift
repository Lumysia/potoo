import Foundation
import PotooInterface
import ZIPFoundation

/// Saves on their way out of Potoo as one .zip that Import Save reads back.
public nonisolated struct SavesExport: Sendable {
    public enum Content: Hashable, Sendable {
        case everything
        case game(TitleID)
        case backup(SaveSnapshot)
    }

    public let content: Content
    public let name: String
    private let services: AppServices

    init(_ content: Content, name: String, services: AppServices) {
        self.content = content
        self.name = Self.fileName(name)
        self.services = services
    }

    /// Writes the file into a folder of its own and returns it.
    public func write() async throws(Reason) -> URL {
        let work = services.system.storage.folder(.temporary).appendingPathComponent("saves-export-\(UUID().uuidString)", isDirectory: true)
        do throws(Reason) {
            let folder = work.appendingPathComponent(name, isDirectory: true)
            let player = try await services.players.all().first { $0.id == services.player }?.name ?? ""
            guard try await fill(folder, player: player) else { throw Reason.notFound }
            let archive = work.appendingPathComponent("\(name).zip")
            try await Self.zip(folder, to: archive)
            return archive
        } catch {
            try? FileManager.default.removeItem(at: work)
            throw error
        }
    }

    private func fill(_ folder: URL, player: String) async throws(Reason) -> Bool {
        switch content {
        case .game(let title):
            return try await services.saves.export(title, playedBy: player, to: folder)
        case .backup(let backup):
            try await services.saves.export(backup, playedBy: player, to: folder)
            return true
        case .everything:
            let names = Dictionary(try await services.library.items().map { ($0.entry.title, $0.entry.name.resolved()) }) { first, _ in first }
            var isFilled = false
            var used: Set<String> = []
            for title in try await services.saves.titles() {
                var game = Self.fileName(names[title] ?? title.rawValue)
                if !used.insert(game.lowercased()).inserted { game += " \(title.rawValue)" }
                if try await services.saves.export(title, playedBy: player, to: folder.appendingPathComponent(game, isDirectory: true)) { isFilled = true }
            }
            return isFilled
        }
    }

    static func fileName(_ name: String) -> String {
        let kept = name.components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters).union(.newlines)).joined(separator: " ")
        let trimmed = kept.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".")))
        return trimmed.isEmpty ? "Save" : String(trimmed.prefix(80))
    }

    @concurrent
    private static func zip(_ folder: URL, to archive: URL) async throws(Reason) {
        do {
            try FileManager.default.zipItem(at: folder, to: archive, shouldKeepParent: false, compressionMethod: .deflate)
            try FileManager.default.removeItem(at: folder)
        } catch {
            throw Reason(error)
        }
    }
}

extension AppModel {
    public func export(_ content: SavesExport.Content, name: String) -> SavesExport {
        SavesExport(content, name: name, services: services)
    }

    public func hasSaves() async -> Bool {
        await ((try? services.saves.titles()) ?? []).isEmpty == false
    }
}
