import Foundation
import PotooInterface
#if canImport(Darwin)
import Darwin
#endif

public enum FileCloner {
    public static func clone(_ source: URL, to destination: URL) throws(Reason) {
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true, reason: "clone")
        #if canImport(Darwin)
        if clonefile(source.path, destination.path, 0) == 0 { return }
        guard errno == ENOTSUP || errno == EXDEV else {
            throw Reason.unexpected.with(["operation": "clone", "errno": String(errno)])
        }
        #endif
        do {
            try FileManager.default.copyItem(at: source, to: destination)
        } catch {
            throw Reason.unexpected.with(["operation": "copy", "error": String(describing: error)])
        }
    }

    public static func hardLink(_ source: URL, to destination: URL) throws(Reason) {
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true, reason: "link")
        guard link(source.path, destination.path) == 0 else {
            throw Reason.unexpected.with(["operation": "link", "errno": String(errno)])
        }
    }

    public static func setModificationDate(_ date: Date, of file: URL) throws(Reason) {
        do {
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        } catch {
            throw Reason.unexpected.with(["operation": "set-mtime", "error": String(describing: error)])
        }
    }

    public static func makeReadOnly(_ file: URL) throws(Reason) {
        do {
            try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: file.path)
        } catch {
            throw Reason.unexpected.with(["operation": "read-only", "error": String(describing: error)])
        }
    }

    public static func remove(_ item: URL) throws(Reason) {
        guard FileManager.default.fileExists(atPath: item.path) else { return }
        do {
            try FileManager.default.removeItem(at: item)
        } catch {
            throw Reason.unexpected.with(["operation": "remove", "error": String(describing: error)])
        }
    }

    public static func move(_ source: URL, to destination: URL) throws(Reason) {
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true, reason: "move")
        do {
            try FileManager.default.moveItem(at: source, to: destination)
        } catch {
            throw Reason.unexpected.with(["operation": "move", "error": String(describing: error)])
        }
    }
}

extension FileManager {
    package func createDirectory(at url: URL, withIntermediateDirectories: Bool, reason operation: String) throws(Reason) {
        do {
            try createDirectory(at: url, withIntermediateDirectories: withIntermediateDirectories)
        } catch {
            throw Reason.unexpected.with(["operation": operation, "error": String(describing: error)])
        }
    }
}
