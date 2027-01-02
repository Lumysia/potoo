import Foundation
import Observation
import PotooInterface
import ZIPFoundation

@Observable
public final class SaveImportModel {
    public struct Question: Identifiable {
        public let id = UUID()
        public let item: String
        public let save: FoundSave
        public let games: [LibraryEntry]
        public let players: [Player]
    }

    public struct Answer: Sendable {
        public var title: TitleID?
        public var player: Player?

        public init(title: TitleID? = nil, player: Player? = nil) {
            self.title = title
            self.player = player
        }
    }

    public enum Outcome: Hashable, Sendable {
        case imported(game: String, player: String)
        case alreadyIn(game: String, player: String)
        case waitsForGame(game: String)
        case noSave(item: String)
        case skipped(item: String)
        case failed(item: String, Reason)
    }

    public static let doneFolder = "Done"
    public static let notImportedFolder = "Not Imported"

    public let folder: URL
    public private(set) var question: Question?
    public private(set) var outcomes: [Outcome] = []
    public private(set) var isWorking = false

    private static let log = Log("saves.import")
    private let services: AppServices
    private var hints: [String: TitleID] = [:]
    private var answering: CheckedContinuation<Answer?, Never>?
    private var again = false

    public init(services: AppServices) {
        self.services = services
        folder = services.importFolder
    }

    public func bring(_ urls: [URL], for title: TitleID? = nil) async {
        for url in urls {
            do {
                let name = try await copyIn(url)
                if let title { hints[name] = title }
            } catch {
                outcomes.append(failed(url.lastPathComponent, Reason(error)))
            }
        }
        await pickUp()
    }

    public func pickUp() async {
        guard !isWorking else {
            again = true
            return
        }
        isWorking = true
        defer { isWorking = false }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        repeat {
            again = false
            for item in waitingItems() { await take(item) }
        } while again
    }

    public func answer(_ answer: Answer?) {
        question = nil
        answering?.resume(returning: answer)
        answering = nil
    }

    public func clearOutcomes() {
        outcomes = []
    }

    private func waitingItems() -> [URL] {
        let reserved: Set<String> = [Self.doneFolder, Self.notImportedFolder]
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { !$0.hasPrefix(".") && !reserved.contains($0) }.sorted().map { folder.appendingPathComponent($0) }
    }

    private func take(_ item: URL) async {
        let name = item.lastPathComponent
        let unpacked: URL?
        do {
            unpacked = try await unpack(item)
        } catch {
            outcomes.append(failed(name, ZipFile.problem(error)))
            file(item, into: Self.notImportedFolder)
            return
        }
        defer { if let unpacked { try? FileManager.default.removeItem(at: unpacked.deletingLastPathComponent()) } }
        let found: [FoundSave]
        do throws(Reason) {
            found = try await services.saves.findSaves(in: unpacked ?? item, of: hints[name])
        } catch {
            outcomes.append(failed(name, error))
            file(item, into: Self.notImportedFolder)
            return
        }
        guard !found.isEmpty else {
            outcomes.append(.noSave(item: name))
            file(item, into: Self.notImportedFolder)
            return
        }
        var waits = false
        var skipped = false
        var isAside = false
        for save in found {
            for outcome in await put(save, in: unpacked ?? item, from: name) {
                switch outcome {
                case .waitsForGame:
                    waits = true
                    outcomes.append(outcome)
                case .skipped:
                    skipped = true
                default:
                    if outcome == .noSave(item: name) { isAside = true }
                    outcomes.append(outcome)
                }
            }
        }
        if skipped { outcomes.append(.skipped(item: name)) }
        guard !waits else { return }
        hints[name] = nil
        file(item, into: skipped || isAside ? Self.notImportedFolder : Self.doneFolder)
    }

    private func put(_ save: FoundSave, in source: URL, from item: String) async -> [Outcome] {
        let read: ([LibraryItem], [Player])
        do throws(Reason) {
            read = (try await services.library.items(), try await services.players.all())
        } catch {
            return [failed(item, error)]
        }
        let (items, players) = read
        let entries = items.map(\.entry).sorted { $0.name.resolved().localizedStandardCompare($1.name.resolved()) == .orderedAscending }
        var title = save.title
        let named = save.player.flatMap { named in players.first { $0.name.localizedCaseInsensitiveCompare(named) == .orderedSame } }
        var player = named ?? (players.count == 1 || save.kind == .device ? players.first : nil)
        if title == nil || player == nil {
            guard let answer = await ask(Question(item: item, save: save, games: title == nil ? entries : [], players: player == nil ? players : [])) else { return [.skipped(item: item)] }
            title = title ?? answer.title
            player = player ?? answer.player
        }
        guard let title, let player else { return [.skipped(item: item)] }
        let game = entries.first { $0.title == title }?.name.resolved() ?? title.rawValue
        var saves = [save]
        if save.isUnplaced {
            do throws(Reason) {
                saves = try await services.saves.findSaves(in: source, of: title)
            } catch {
                return [failed(item, error)]
            }
            guard !saves.isEmpty else { return [.noSave(item: item)] }
        }
        var outcomes: [Outcome] = []
        for save in saves { outcomes.append(await take(save, from: item, for: player, of: title, called: game)) }
        return outcomes
    }

    private func take(_ save: FoundSave, from item: String, for player: Player, of title: TitleID, called game: String) async -> Outcome {
        do throws(Reason) {
            guard try await services.saves.importSave(save, of: title, slot: player.slot) != nil else { return .alreadyIn(game: game, player: player.name) }
            return .imported(game: game, player: player.name)
        } catch {
            if error == .busy { return .waitsForGame(game: game) }
            return failed(item, error)
        }
    }

    private func failed(_ item: String, _ reason: Reason) -> Outcome {
        Self.log.problem("import reason=\(reason)")
        return .failed(item: item, reason)
    }

    private func ask(_ question: Question) async -> Answer? {
        await withCheckedContinuation { continuation in
            answering = continuation
            self.question = question
        }
    }

    private func copyIn(_ url: URL) async throws -> String {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if url.standardizedFileURL.deletingLastPathComponent().path == folder.standardizedFileURL.path { return url.lastPathComponent }
        let work = workFolder()
        defer { try? FileManager.default.removeItem(at: work) }
        let copy = work.appendingPathComponent(url.lastPathComponent)
        try await Self.copy(url, to: copy)
        let target = Self.free(url.lastPathComponent, in: folder)
        try FileManager.default.moveItem(at: copy, to: target)
        return target.lastPathComponent
    }

    private func unpack(_ item: URL) async throws -> URL? {
        guard item.pathExtension.lowercased() == "zip" else { return nil }
        let work = workFolder()
        do {
            return try await Self.unzip(item, into: work)
        } catch {
            try? FileManager.default.removeItem(at: work)
            throw error
        }
    }

    private func workFolder() -> URL {
        services.system.storage.folder(.temporary).appendingPathComponent("import-\(UUID().uuidString)", isDirectory: true)
    }

    @concurrent
    private nonisolated static func copy(_ url: URL, to copy: URL) async throws {
        let scoped = url.startAccessingScope()
        defer { if scoped { url.stopAccessingScope() } }
        try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: url, to: copy)
    }

    @concurrent
    private nonisolated static func unzip(_ item: URL, into work: URL) async throws -> URL {
        let target = work.appendingPathComponent(item.deletingPathExtension().lastPathComponent, isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try FileManager.default.unzipItem(at: item, to: target)
        return target
    }

    private func file(_ item: URL, into name: String) {
        let place = folder.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        try? FileManager.default.moveItem(at: item, to: Self.free(item.lastPathComponent, in: place))
    }

    private static func free(_ name: String, in folder: URL) -> URL {
        let base = (name as NSString).deletingPathExtension
        let suffix = (name as NSString).pathExtension
        var candidate = folder.appendingPathComponent(name)
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent(suffix.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(suffix)")
            number += 1
        }
        return candidate
    }
}

nonisolated extension URL {
    func startAccessingScope() -> Bool {
        #if canImport(Darwin)
        startAccessingSecurityScopedResource()
        #else
        false
        #endif
    }

    func stopAccessingScope() {
        #if canImport(Darwin)
        stopAccessingSecurityScopedResource()
        #endif
    }
}
