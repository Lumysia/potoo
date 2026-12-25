import Foundation

public enum SystemPython {
    /// The interpreter behind `/usr/bin/python3`. On a Mac that is a stand-in which looks for Python
    /// in `DEVELOPER_DIR`, so it can't run with a made-up one.
    public static let path: String = {
        let process = Process(), output = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/python3")
        process.arguments = ["-c", "import sys; print(sys.executable)"]
        process.standardOutput = output
        guard (try? process.run()) != nil else { return "/usr/bin/python3" }
        let said = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: said, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }()
}
