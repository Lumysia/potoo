import Foundation

extension Data {
    /// Writes a program a test then starts. Linux refuses to start a file that any process holds
    /// open for writing ("text file busy"), and a program another test starts at that moment holds
    /// a copy of this process's open files for an instant. So another process writes it.
    public func writeRunnable(to file: URL) throws {
        let source = FileManager.default.temporaryDirectory.appending(path: "runnable-\(UUID().uuidString)")
        try write(to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/install")
        process.arguments = ["-m", "755", source.path, file.path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: file.path]) }
    }
}
