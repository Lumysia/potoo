import Foundation

/// Calls `changed` whenever an entry comes or goes directly in a folder, until it is released.
/// Nil where the folder can't be opened or the system has no such signal.
final class FolderWatch: Sendable {
    #if canImport(Darwin)
    private let source: any DispatchSourceFileSystemObject

    init?(_ folder: URL, changed: @escaping @Sendable () -> Void) {
        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return nil }
        source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .delete, .rename], queue: .global(qos: .utility))
        source.setEventHandler(handler: changed)
        source.setCancelHandler { close(descriptor) }
        source.resume()
    }

    deinit {
        source.cancel()
    }
    #else
    init?(_ folder: URL, changed: @escaping @Sendable () -> Void) {
        nil
    }
    #endif
}
