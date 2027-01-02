import Foundation
import Observation
import PotooInterface

/// Adds games from files the player has, on a device that can prepare them by itself. There is one
/// for the app, so every page with the button shows the same progress.
@Observable
public final class GameFilesModel {
    public private(set) var isTakingFiles = false
    public var failure: Reason?

    private let services: AppServices

    public init(services: AppServices) {
        self.services = services
    }

    /// Endings of the files this device can add; empty where it can't add any.
    public var endings: [String] { services.gameFiles?.fileEndings.sorted() ?? [] }

    public func add(_ files: [URL]) async -> Bool {
        guard let gameFiles = services.gameFiles, !files.isEmpty, !isTakingFiles else { return false }
        isTakingFiles = true
        defer { isTakingFiles = false }
        failure = await attempt { try await self.services.add(files, through: gameFiles) }
        return failure == nil
    }
}
