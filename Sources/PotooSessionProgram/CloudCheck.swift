import Foundation

/// Whether this program can keep a file in the iCloud folder once the app that started it is gone.
public struct CloudCheck: Sendable {
    public static let command = "check-cloud"

    public struct Report: Codable, Equatable, Sendable {
        public var at: Date
        public var steps: [String]
        public var failure: String?
    }

    private struct Unread: Error {}

    let folder: URL
    let report: URL

    public init(folder: URL, report: URL) {
        self.folder = folder
        self.report = report
    }

    public func run() {
        var steps: [String] = [], failure: String?
        let place = folder.appendingPathComponent(".potoo-session-check", isDirectory: true)
        let staged = place.appendingPathComponent("staged"), file = place.appendingPathComponent("save")
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: place, withIntermediateDirectories: true)
            for text in ["first", "second"] {
                try Data(text.utf8).write(to: staged)
                guard rename(staged.path, file.path) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
                guard try Data(contentsOf: file) == Data(text.utf8) else { throw Unread() }
                steps.append("wrote and read \(text)")
            }
        } catch {
            failure = String(describing: error)
        }
        do {
            try manager.removeItem(at: place)
            steps.append("removed")
        } catch {
            failure = failure ?? String(describing: error)
        }
        try? JSONEncoder().encode(Report(at: Date(), steps: steps, failure: failure)).write(to: report, options: .atomic)
    }
}
