import Foundation
import Observation
import PotooInterface

/// The settings page for the files of the player's own console.
@Observable
public final class SystemFilesModel {
    public private(set) var state = SystemFilesState()
    /// System data is being read out of the chosen folder.
    public private(set) var isImporting = false
    public var failure: Reason?
    private let files: any SystemFiles

    public init(files: any SystemFiles) {
        self.files = files
    }

    public func reload() async {
        state = await files.state()
    }

    public func importKeys(from file: URL) async {
        failure = await attempt { try await self.files.importKeys(from: file) }
        await reload()
    }

    public func removeKeys() async {
        failure = await attempt { try await self.files.removeKeys() }
        await reload()
    }

    public func importSystemData(from folder: URL) async {
        isImporting = true
        failure = await attempt { try await self.files.importSystemData(from: folder) }
        isImporting = false
        await reload()
    }

    public func removeSystemData() async {
        failure = await attempt { try await self.files.removeSystemData() }
        await reload()
    }
}
