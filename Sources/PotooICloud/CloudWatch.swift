#if canImport(Darwin)
import Foundation

@MainActor
final class CloudWatch {
    private let query = NSMetadataQuery()
    private var observers: [NSObjectProtocol] = []

    nonisolated static func changes() -> AsyncStream<[URL]> {
        let (changes, continuation) = AsyncStream.makeStream(of: [URL].self)
        let watch = Task { @MainActor in CloudWatch { continuation.yield($0) } }
        continuation.onTermination = { _ in
            Task { await watch.value.stop() }
        }
        return changes
    }

    private init(changed: @escaping @Sendable ([URL]) -> Void) {
        query.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope]
        query.predicate = NSPredicate(value: true)
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: query, queue: .main) { _ in changed([]) })
        observers.append(center.addObserver(forName: .NSMetadataQueryDidUpdate, object: query, queue: .main) { note in
            let keys = [NSMetadataQueryUpdateAddedItemsKey, NSMetadataQueryUpdateChangedItemsKey, NSMetadataQueryUpdateRemovedItemsKey]
            let items = keys.flatMap { (note.userInfo?[$0] as? [NSMetadataItem]) ?? [] }
            changed(items.compactMap { $0.value(forAttribute: NSMetadataItemURLKey) as? URL })
        })
        query.start()
    }

    private func stop() {
        query.stop()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
    }
}
#endif
