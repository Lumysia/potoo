import Foundation
import PotooInterface
import Synchronization
#if canImport(os)
import os
#endif

/// The app's log: each line goes to the system log and to `potoo.log` in `folder`, which a
/// device's files can be copied from; the previous run's file is kept as `potoo.prev.log`.
public final class LiveLog: LogSink {
    private let file: Mutex<FileHandle?>
    private let subsystem: String
    private static let stamp = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    public init(folder: URL, subsystem: String) {
        self.subsystem = subsystem
        let manager = FileManager.default
        let current = folder.appendingPathComponent("potoo.log")
        let previous = folder.appendingPathComponent("potoo.prev.log")
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
        try? manager.removeItem(at: previous)
        try? manager.moveItem(at: current, to: previous)
        manager.createFile(atPath: current.path, contents: nil)
        file = Mutex(try? FileHandle(forWritingTo: current))
    }

    public func write(area: String, line: String, problem: Bool) {
        #if canImport(os)
        Logger(subsystem: subsystem, category: area).log(level: problem ? .error : .info, "\(line, privacy: .public)")
        #endif
        let stamped = "\(Date().formatted(Self.stamp)) \(area)\(problem ? " !" : "") \(line)\n"
        file.withLock { _ = try? $0?.write(contentsOf: Data(stamped.utf8)) }
    }
}
