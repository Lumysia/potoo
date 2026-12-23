import Foundation
import PotooInterface
import Synchronization
#if canImport(os)
import os
#endif

/// How much of the log is kept: the files together stay under `totalBytes`, and a file
/// untouched for longer than `age` is deleted. The newest file grows to a tenth of the
/// total before it is set aside, and the set-aside files fit in the rest.
public struct LogRetention: Sendable {
    public var totalBytes: Int
    public var age: TimeInterval

    public static let standard = LogRetention(totalBytes: 20_000_000, age: 7 * 24 * 3600)

    public var segmentBytes: Int { max(1, totalBytes / 10) }

    public init(totalBytes: Int, age: TimeInterval) {
        self.totalBytes = totalBytes
        self.age = age
    }
}

/// The app's log: each line goes to the system log and to `potoo.log` in `folder`, which a
/// device's files can be copied from. `potoo.log` is appended to across launches; when it
/// is full it is set aside as `potoo.<time>.log` and the oldest files go first once
/// `retention` is exceeded.
public final class LiveLog: LogSink {
    private struct Current {
        var handle: FileHandle?
        var size: Int
    }

    private static let name = "potoo.log"
    private static let stamp = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let fileStamp = Date.ISO8601FormatStyle(dateSeparator: .omitted, timeSeparator: .omitted, includingFractionalSeconds: true)

    private let folder: URL
    private let subsystem: String
    private let retention: LogRetention
    private let current: Mutex<Current>

    public init(folder: URL, subsystem: String, retention: LogRetention = .standard) {
        self.folder = folder
        self.subsystem = subsystem
        self.retention = retention
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        Self.prune(folder, retention, now: Date())
        current = Mutex(Self.open(folder))
    }

    public func write(area: String, line: String, problem: Bool) {
        #if canImport(os)
        Logger(subsystem: subsystem, category: area).log(level: problem ? .error : .info, "\(line, privacy: .public)")
        #endif
        let data = Data("\(Date().formatted(Self.stamp)) \(area)\(problem ? " !" : "") \(line)\n".utf8)
        current.withLock { file in
            if file.size > 0, file.size + data.count > retention.segmentBytes { setAside(&file) }
            if (try? file.handle?.write(contentsOf: data)) != nil { file.size += data.count }
        }
    }

    private func setAside(_ file: inout Current) {
        try? file.handle?.close()
        try? FileManager.default.moveItem(at: folder.appendingPathComponent(Self.name), to: freeArchive())
        Self.prune(folder, retention, now: Date())
        file = Self.open(folder)
    }

    private func freeArchive() -> URL {
        var time = Date()
        while true {
            let archive = folder.appendingPathComponent("potoo.\(time.formatted(Self.fileStamp)).log")
            guard FileManager.default.fileExists(atPath: archive.path) else { return archive }
            time += 0.001
        }
    }

    private static func open(_ folder: URL) -> Current {
        let url = folder.appendingPathComponent(name)
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        guard let handle = try? FileHandle(forWritingTo: url) else { return Current(handle: nil, size: 0) }
        let size = (try? handle.seekToEnd()).map(Int.init) ?? 0
        return Current(handle: handle, size: size)
    }

    private static func prune(_ folder: URL, _ retention: LogRetention, now: Date) {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
        var files: [(url: URL, modified: Date, size: Int)] = []
        for url in urls where url.lastPathComponent.hasPrefix("potoo.") && url.pathExtension == "log" {
            let values = try? url.resourceValues(forKeys: Set(keys))
            let modified = values?.contentModificationDate ?? now
            if now.timeIntervalSince(modified) > retention.age {
                try? FileManager.default.removeItem(at: url)
            } else {
                files.append((url, modified, values?.fileSize ?? 0))
            }
        }
        let archives = files.filter { $0.url.lastPathComponent != name }.sorted { $0.modified < $1.modified }
        var kept = archives.reduce(0) { $0 + $1.size }
        for archive in archives where kept > retention.totalBytes - retention.segmentBytes {
            try? FileManager.default.removeItem(at: archive.url)
            kept -= archive.size
        }
    }
}
