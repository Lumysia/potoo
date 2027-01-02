import Foundation

/// What every import that takes a `.zip` tells about one it can't use.
public enum ZipFile {
    /// Whether `file` is a zip by its name or its first bytes. One that broke off while it was
    /// copied or downloaded counts too.
    public static func isZip(_ file: URL) -> Bool {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder), !isFolder.boolValue else { return false }
        return file.pathExtension.lowercased() == "zip" || startsAsZip(file)
    }

    /// Why a zip couldn't be unpacked: its own fault, unless the system or the player stopped it.
    public static func problem(_ error: any Error) -> Reason {
        switch error {
        case is Reason, is CancellationError, is CocoaError, is POSIXError: Reason(error)
        default: .archiveDamaged.with(["error": String(describing: error)])
        }
    }

    private static func startsAsZip(_ file: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 4)) == Data([0x50, 0x4B, 0x03, 0x04])
    }
}
