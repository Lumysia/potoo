import GRDB
import PotooInterface

public struct InstalledBuilds: Sendable {
    let database: any DatabaseReader
    let folder: InstallFolder
    let device: DeviceInfo

    public init(database: any DatabaseReader, storage: any AppStorage, device: DeviceInfo) {
        self.database = database
        self.device = device
        folder = InstallFolder(root: storage.folder(.installs))
    }

    public func current(of title: TitleID) async throws(Reason) -> InstalledBuild? {
        do {
            return try await database.read { db in try InstallTables.record(title, db) }?.current.map { folder.installed($0, on: device) }
        } catch {
            throw Reason(error)
        }
    }
}
