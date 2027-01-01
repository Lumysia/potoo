import Foundation

/// The log of a host an app runs, which its cable helper and the system append to as well. Past its
/// size the newest part moves to a file beside it and the log starts over.
struct HostLog {
    static let largestBytes = 5_000_000

    private let url: URL
    private let largest: Int
    private let descriptor: Int32

    init?(folder: URL, largest: Int = HostLog.largestBytes) {
        url = folder.appending(path: "serve.log")
        self.largest = largest
        descriptor = open(url.path, O_WRONLY | O_CREAT | O_APPEND, 0o644)
        guard descriptor >= 0 else { return nil }
    }

    var earlier: URL { url.deletingLastPathComponent().appending(path: "serve.earlier.log") }

    func takeStandardError() {
        dup2(descriptor, STDERR_FILENO)
    }

    /// The file stays the same one, since others hold it open.
    func trim() {
        guard let file = try? FileHandle(forReadingFrom: url), let size = try? file.seekToEnd(), size > UInt64(largest) else { return }
        defer { try? file.close() }
        try? file.seek(toOffset: size - UInt64(largest))
        let newest = (try? file.read(upToCount: largest)) ?? Data()
        try? newest.write(to: earlier, options: .atomic)
        ftruncate(descriptor, 0)
    }

    func keepSmall() async {
        while !Task.isCancelled {
            trim()
            try? await Task.sleep(for: .seconds(30))
        }
    }
}
