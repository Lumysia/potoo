import struct BurrowCore.AppData
import struct BurrowCore.LatestRecords
import Foundation
import GRDB
import PotooBurrow
import PotooInterface

/// Carries install intents between this device's tables and Burrow. Burrow's change stream only
/// says that something changed; the intents are read afresh behind a fence, so one written here
/// meanwhile isn't overwritten by an older one.
struct IntentSync: Sendable {
    private static let kind = LatestRecords<String, InstallIntent>(InstallIntent.self)

    let database: any DatabaseWriter
    let burrow: AppData
    private let sending = Rounds()

    init(database: any DatabaseWriter, burrow: AppData) {
        self.database = database
        self.burrow = burrow
    }

    func changes() -> AsyncStream<[String: InstallIntent]> {
        burrow.changes(in: Self.kind)
    }

    func send() async {
        await sending.run { try? await InstallTables.outbox.pump(database, to: burrow) }
    }

    func receive(_ adopt: (InstallIntent, RecordOutbox.Fence) async -> Void) async {
        guard let fence = try? await database.write({ db in try InstallTables.outbox.fence(in: db) }),
              let intents = try? await burrow.values(in: Self.kind)
        else { return }
        for (key, intent) in intents.sorted(by: { $0.key < $1.key }) where key == intent.recordKey {
            await adopt(intent, fence)
        }
    }
}
