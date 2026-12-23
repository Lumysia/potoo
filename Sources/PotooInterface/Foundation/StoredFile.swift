import Foundation

/// One value kept as a JSON file of its own. Only a file that isn't there counts as nothing
/// saved yet; one that is there and can't be read is refused with `Reason.unreadableData` and
/// stays as it is, so a change never replaces what it couldn't read.
public struct StoredFile<Value: Codable & Sendable>: Sendable {
    public let url: URL

    public init(_ url: URL) {
        self.url = url
    }

    public var exists: Bool { FileManager.default.fileExists(atPath: url.path) }

    /// The saved value; nil when nothing was saved yet.
    public func read() throws(Reason) -> Value? {
        do {
            return try JSONDecoder().decode(Value.self, from: Data(contentsOf: url))
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        } catch {
            throw Reason.unreadableData.with(["file": url.lastPathComponent, "error": String(describing: error)])
        }
    }

    public func write(_ value: Value) throws(Reason) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(value).write(to: url, options: .atomic)
        } catch {
            throw Reason(error)
        }
    }

    /// Saves the value with `edit` applied, starting from `initial` when nothing was saved yet.
    public func change(from initial: Value, _ edit: (inout Value) -> Void) throws(Reason) {
        var value = try read() ?? initial
        edit(&value)
        try write(value)
    }
}
