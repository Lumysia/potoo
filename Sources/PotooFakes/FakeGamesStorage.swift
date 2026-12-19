import Foundation
import PotooInterface

/// A games folder in memory: a move takes the folder at once, or fails with a set reason, and
/// reports its bytes in a few steps.
public actor FakeGamesStorage: GamesStorage {
    public static let defaultFolder = URL(fileURLWithPath: "/Potoo/installs", isDirectory: true)

    private var current: GamesLocation
    private var refusal: Reason?
    private let bytes: Int64
    private let hub = EventHub<Void>()
    public private(set) var moves: [URL?] = []

    public init(bytes: Int64 = 42_000_000_000, availableBytes: Int64 = 1_300_000_000_000) {
        self.bytes = bytes
        current = GamesLocation(folder: Self.defaultFolder, isDefault: true, presence: .connected, volumeName: "", availableBytes: availableBytes)
    }

    /// Makes every plan and move fail with `reason` until it is cleared.
    public func refuse(with reason: Reason?) {
        refusal = reason
    }

    /// Stands for a drive connected or ejected: the location's presence changes and readers hear of it.
    public func setPresence(_ presence: FolderPresence) {
        current.presence = presence
        hub.send(())
    }

    public func location() async -> GamesLocation {
        current
    }

    public func plan(to chosen: URL?) async throws(Reason) -> GamesMove? {
        if let refusal { throw refusal }
        let folder = Self.folder(for: chosen)
        guard folder != current.folder else { return nil }
        return GamesMove(chosen: chosen, folder: folder, volumeName: FolderPresence.volumeName(of: folder), bytes: bytes, copies: true)
    }

    public func move(to chosen: URL?, progress: @escaping @Sendable (Int64) -> Void) async throws(Reason) {
        guard let plan = try await plan(to: chosen) else { return }
        for step in 1...4 {
            if Task.isCancelled { throw .cancelled }
            await Task.yield()
            progress(plan.bytes * Int64(step) / 4)
        }
        moves.append(chosen)
        current.folder = plan.folder
        current.isDefault = chosen == nil
        current.volumeName = plan.volumeName
    }

    public nonisolated func changes() -> AsyncStream<Void> {
        hub.subscribe()
    }

    private static func folder(for chosen: URL?) -> URL {
        chosen.map { $0.appendingPathComponent("Potoo Games", isDirectory: true) } ?? defaultFolder
    }
}
