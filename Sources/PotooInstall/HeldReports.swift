import Foundation
import GRDB
import PotooInterface

/// Tells each host whose builds changed here which of its chunks this device keeps. A host's
/// change is cleared only if no newer one came while it was sent, so one it didn't get is sent
/// again with the next report.
struct HeldReports: Sendable {
    let database: any DatabaseWriter
    let client: any BuildServiceClient
    let folder: InstallFolder
    let device: DeviceInfo
    let log: Log
    private let sending = Rounds()

    init(database: any DatabaseWriter, client: any BuildServiceClient, folder: InstallFolder, device: DeviceInfo, log: Log) {
        self.database = database
        self.client = client
        self.folder = folder
        self.device = device
        self.log = log
    }

    func report() async {
        await sending.run {
            do {
                try await reportChanged()
            } catch {
                log.problem("phase=held-report-failed reason=\(Reason(error).logged)")
            }
        }
    }

    private func reportChanged() async throws {
        let (changed, records) = try await database.write { db in (try InstallTables.heldChanged(db), try InstallTables.records(db)) }
        for (host, revision) in changed {
            let builds = records.flatMap(\.builds).filter { $0.host == host }
            let held = Set(builds.flatMap { $0.chunks(for: device).map(\.digest) }).filter { folder.has($0) }
            do {
                try await client.reportHeld(HeldChunks(device: device.id, chunks: held.sorted()), to: host)
                try await database.write { db in try InstallTables.clearHeldChanged(host, revision: revision, db) }
            } catch {
                log.note("phase=held-report-waits reason=\(Reason(error).logged)")
            }
        }
    }
}
