import Foundation
import PotooInterface

/// The parts a build is made of and where each goes in the installed game's folder: what the engines
/// that need no more than that keep in `ArtifactManifest.engineData`.
public struct PartList: Codable, Hashable, Sendable {
    public enum Form: String, Codable, Hashable, Sendable {
        case file
        case archive
    }

    public struct Entry: Codable, Hashable, Sendable {
        public var path: String
        public var chunk: Digest
        public var form: Form
        public var variant: String?

        public init(path: String, chunk: Digest, form: Form, variant: String? = nil) {
            self.path = path
            self.chunk = chunk
            self.form = form
            self.variant = variant
        }
    }

    public var entries: [Entry]

    public init(entries: [Entry]) {
        self.entries = entries
    }

    public init(engineData: Data) throws(Reason) {
        self = try Wire.decode(PartList.self, from: engineData)
    }

    public func engineData() throws(Reason) -> Data {
        try Wire.encode(self)
    }
}

extension PartList {
    /// Puts the parts `build` has into `root`, which starts out empty.
    public func lay(_ build: InstalledBuild, in root: URL) throws(Reason) {
        let manager = FileManager.default
        do {
            if manager.fileExists(atPath: root.path) { try manager.removeItem(at: root) }
            try manager.createDirectory(at: root, withIntermediateDirectories: true)
        } catch {
            throw Reason(error)
        }
        for entry in entries {
            guard let source = build.files[entry.chunk] else { continue }
            let target = try RelativePath.resolve(entry.path, in: root)
            switch entry.form {
            case .file:
                do {
                    try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try manager.linkItem(at: source, to: target)
                } catch {
                    throw Reason(error)
                }
            case .archive:
                try Ustar.extract(source, into: target)
            }
        }
    }

    /// Whether the files laid as they are still share their storage with the device's store.
    public func sharesStore(_ build: InstalledBuild) -> Bool {
        let root = build.folder.standardizedFileURL
        for entry in entries where entry.form == .file {
            guard let source = build.files[entry.chunk] else { continue }
            guard let target = try? RelativePath.resolve(entry.path, in: root), let stored = Self.identity(of: source), Self.identity(of: target) == stored else { return false }
        }
        return true
    }

    private static func identity(of file: URL) -> [UInt64]? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              let number = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value, let system = (attributes[.systemNumber] as? NSNumber)?.uint64Value else { return nil }
        return [system, number]
    }
}
