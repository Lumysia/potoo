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
        if !((try? FileManager.default.contentsOfDirectory(atPath: target.path)) ?? []).isEmpty {
            throw Reason.gamesFolderTaken.with(["folder": target.path])
        }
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
        guard let plan = try await plan(to: chosen) else { return }
        let current = games.folder
        let manager = FileManager.default
        let log = Log("storage")
        let started = ContinuousClock.now
        log.note("phase=move-start bytes=\(plan.bytes) copies=\(plan.copies)")
        do {
            if manager.fileExists(atPath: plan.folder.path) { try manager.removeItem(at: plan.folder) }
        } catch {
            throw Reason(error)
        }
        if plan.copies {
            let staging = plan.folder.deletingLastPathComponent().appendingPathComponent("." + plan.folder.lastPathComponent + ".moving", isDirectory: true)
            do {
                if manager.fileExists(atPath: staging.path) { try manager.removeItem(at: staging) }
                try FolderCopy.copy(current, to: staging, progress: progress)
                try manager.moveItem(at: staging, to: plan.folder)
            } catch {
                try? manager.removeItem(at: staging)
                let reason = Reason(error)
                log.problem("phase=move-failed reason=\(reason.logged) ms=\((ContinuousClock.now - started).milliseconds)")
                throw reason
            }
        }
        let before = games.current
        try games.write(GamesFolderRecord.Stored(folder: chosen == nil ? nil : plan.folder.path, leaving: current.path))
        do {
            try games.finish()
        } catch {
            log.problem("phase=leave-folder reason=\(error.logged)")
            guard manager.fileExists(atPath: plan.folder.path) else {
                try games.write(before)
                throw error
            }
        }
        log.note("phase=move-done ms=\((ContinuousClock.now - started).milliseconds)")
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
