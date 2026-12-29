import Foundation
import PotooInterface

/// The files of a folder nobody else changes while they are used.
public struct PlainFiles: ChannelFiles {
    public init() {}

    public func bringDown(_ files: [URL]) async throws(Reason) {}

    public func read(_ file: URL) throws(Reason) -> Data {
        do { return try Data(contentsOf: file) } catch { throw Reason(error) }
    }

    public func create(_ folder: URL) throws(Reason) {
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch { throw Reason(error) }
    }

    public func change(_ file: URL, _ body: (URL) throws -> Void) throws(Reason) {
        do { try body(file) } catch { throw Reason(error) }
    }
}
