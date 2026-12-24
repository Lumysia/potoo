import Foundation
import PotooInterface

public actor LiveGamesStorage: GamesStorage {
    static let folderName = "Potoo Games"

    private let storage: LiveStorage
    private var games: GamesFolderRecord { storage.games }

    public init(storage: LiveStorage) {
        self.storage = storage
    }

    public func location() async -> GamesLocation {
        let folder = games.folder
        let presence = FolderPresence.of(folder, volumes: games.volumes)
        return GamesLocation(
            folder: folder,
            isDefault: games.isDefault,
            presence: presence,
            volumeName: FolderPresence.volumeName(of: folder, volumes: games.volumes),
            availableBytes: presence == .disconnected ? nil : try? await storage.availableBytes(in: .installs)
        )
    }

    public func plan(to chosen: URL?) async throws(Reason) -> GamesMove? {
        let current = games.folder
        let target = chosen.map { $0.appendingPathComponent(Self.folderName, isDirectory: true) } ?? games.defaultFolder
        guard GameFolderList.normalized(target.path) != GameFolderList.normalized(current.path) else { return nil }
        let volume = FolderPresence.volumeName(of: target, volumes: games.volumes)
        if FolderPresence.of(current, volumes: games.volumes) == .disconnected {
            throw Reason.gamesLocationDisconnected.with(["volume": FolderPresence.volumeName(of: current, volumes: games.volumes)])
        }
        let parent = target.deletingLastPathComponent()
        switch FolderPresence.of(parent, volumes: games.volumes) {
        case .connected: break
        case .disconnected: throw Reason.gamesLocationDisconnected.with(["volume": volume])
        case .missing: throw Reason.notFound.with(["folder": parent.path])
        }
        if GameFolderList.covers(current.path, target.path) || GameFolderList.covers(target.path, current.path) {
            throw .gamesLocationInside
        }
        guard try GamesFolder.isFree(target) else { throw Reason.gamesFolderTaken.with(["folder": target.path]) }
        let holding = FileManager.default.fileExists(atPath: current.path)
        let bytes = holding ? try FolderCopy.size(of: current) : 0
        let sameVolume = Volume.same(Volume.existing(current), parent)
        let holdsHardLinks = try Self.holdsHardLinks(parent)
        if !sameVolume {
            guard holdsHardLinks else {
                throw Reason.gamesLocationNoHardLinks.with(["volume": volume])
            }
            let free = try Volume.freeBytes(at: parent)
            guard bytes + FreeSpace.reserve <= free else {
                throw Reason.notEnoughSpace(needed: bytes + FreeSpace.reserve, available: free, volume: volume)
            }
        }
        return GamesMove(chosen: chosen, folder: target, volumeName: volume, bytes: bytes, copies: holding && !sameVolume)
    }

    /// Copied beside the target and renamed into place, so the target is whole or absent.
    public func move(to chosen: URL?, progress: @escaping @Sendable (Int64) -> Void) async throws(Reason) {
        try? games.finish()
        guard let plan = try await plan(to: chosen) else { return }
        let before = games.current
        let log = Log("storage")
        let started = ContinuousClock.now
        log.note("phase=move-start bytes=\(plan.bytes) copies=\(plan.copies)")
        do throws(Reason) {
            try GamesFolder.clear(plan.folder)
            try move(games.folder, by: plan, settingBack: before, progress: progress)
        } catch {
            log.problem("phase=move-failed reason=\(error.logged) ms=\((ContinuousClock.now - started).milliseconds)")
            throw error
        }
        log.note("phase=move-done ms=\((ContinuousClock.now - started).milliseconds)")
    }

    private func move(_ current: URL, by plan: GamesMove, settingBack before: GamesFolderRecord.Stored, progress: (Int64) -> Void) throws(Reason) {
        let folder = plan.chosen == nil ? nil : plan.folder.path
        guard GamesFolder.exists(current) else { return try games.write(GamesFolderRecord.Stored(folder: folder)) }
        let mark = MoveMark()
        do throws(Reason) {
            try mark.put(in: current)
            if plan.copies {
                let staging = mark.staging(for: plan.folder)
                try games.write(GamesFolderRecord.Stored(folder: before.folder, staging: staging.path, mark: mark))
                try FolderCopy.copy(current, to: staging, progress: progress)
                try Volume.flush(staging)
                try GamesFolder.rename(staging, to: plan.folder)
            }
            try games.write(GamesFolderRecord.Stored(folder: folder, leaving: current.path, mark: mark))
        } catch {
            games.giveUp(mark, in: current, returningTo: before)
            throw error
        }
        do {
            try games.finish()
        } catch {
            guard mark.isIn(plan.folder) else {
                games.giveUp(mark, in: current, returningTo: before)
                throw error
            }
            Log("storage").problem("phase=leave-folder reason=\(error.logged)")
        }
        guard GameFolderList.normalized(games.folder.path) == GameFolderList.normalized(plan.folder.path) else {
            throw Reason.gamesFolderTaken.with(["folder": plan.folder.path])
        }
    }

    public nonisolated func changes() -> AsyncStream<Void> {
        DriveChanges.stream()
    }

    static func holdsHardLinks(_ folder: URL) throws(Reason) -> Bool {
        let probe = folder.appendingPathComponent(".potoo-link-probe-\(UUID().uuidString)")
        let link = probe.appendingPathExtension("link")
        defer {
            try? FileManager.default.removeItem(at: link)
            try? FileManager.default.removeItem(at: probe)
        }
        do {
            try Data().write(to: probe)
        } catch {
            throw Reason(error)
        }
        return (try? FileManager.default.linkItem(at: probe, to: link)) != nil
    }
}
