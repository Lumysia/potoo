#if os(iOS)
import Foundation
import UIKit

/// Follows a folder other apps change. It lets go of it in the background, where a presenter that doesn't answer keeps them waiting.
final class FolderPresenter: NSObject, NSFilePresenter {
    let presentedItemURL: URL?
    let presentedItemOperationQueue = OperationQueue()
    private let changed: @Sendable () -> Void

    private init(_ folder: URL, _ changed: @escaping @Sendable () -> Void) {
        presentedItemURL = folder
        self.changed = changed
    }

    func presentedItemDidChange() { changed() }
    func presentedSubitemDidChange(at url: URL) { changed() }
    func presentedSubitemDidAppear(at url: URL) { changed() }

    static func changes(in folder: URL) -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let following = Task { @MainActor in
                let presenter = FolderPresenter(folder) { continuation.yield() }
                var isFollowing = UIApplication.shared.applicationState != .background
                if isFollowing { NSFileCoordinator.addFilePresenter(presenter) }
                defer { if isFollowing { NSFileCoordinator.removeFilePresenter(presenter) } }
                for await isInFront in appearances() {
                    guard isInFront != isFollowing else { continue }
                    isFollowing = isInFront
                    if isInFront {
                        NSFileCoordinator.addFilePresenter(presenter)
                        continuation.yield()
                    } else {
                        NSFileCoordinator.removeFilePresenter(presenter)
                    }
                }
            }
            continuation.onTermination = { _ in following.cancel() }
        }
    }

    private static func appearances() -> AsyncStream<Bool> {
        AsyncStream { continuation in
            let center = NotificationCenter.default
            nonisolated(unsafe) let observers = [(UIApplication.didEnterBackgroundNotification, false), (UIApplication.willEnterForegroundNotification, true)].map { name, isInFront in
                center.addObserver(forName: name, object: nil, queue: .main) { _ in continuation.yield(isInFront) }
            }
            continuation.onTermination = { _ in observers.forEach(center.removeObserver) }
        }
    }
}
#endif
