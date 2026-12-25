import Foundation
import PotooInterface
import PotooSigning

public struct NxnativeArtifact: Codable, Hashable, Sendable {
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
        self = try Wire.decode(NxnativeArtifact.self, from: engineData)
    }

    public func engineData() throws(Reason) -> Data {
        try Wire.encode(self)
    }
}

package enum Placement {
    static let joinedPipelines = "pipelines"

    static func place(_ build: InstalledBuild, signer: DeviceSigner) throws(Reason) {
        let artifact = try NxnativeArtifact(engineData: build.artifact.engineData)
        let manager = FileManager.default
        let root = build.folder.standardizedFileURL
        try lay(artifact.entries, of: build, in: root)
        let listed = Set(artifact.entries.map(\.chunk))
        for chunk in build.joined where chunk.role == .pipelines && !listed.contains(chunk.digest) {
            guard let source = build.files[chunk.digest] else { continue }
            try Ustar.extract(source, into: root.appendingPathComponent(joinedPipelines, isDirectory: true))
        }
        guard manager.fileExists(atPath: GameLayout(folder: root).launcher.path) || manager.fileExists(atPath: root.appendingPathComponent("DmGame.framework").path) else {
            throw Reason.damagedFile.with(["missing": "code"])
        }
        try GameLayout(folder: root).prepareCode(with: signer)
    }
}

extension Placement {
    package static func lay(_ entries: [NxnativeArtifact.Entry], of build: InstalledBuild, in root: URL) throws(Reason) {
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

    static func sharesStore(_ build: InstalledBuild) -> Bool {
        guard let artifact = try? NxnativeArtifact(engineData: build.artifact.engineData) else { return false }
        return sharesStore(artifact.entries, of: build)
    }

    package static func sharesStore(_ entries: [NxnativeArtifact.Entry], of build: InstalledBuild) -> Bool {
        let root = build.folder.standardizedFileURL
        for entry in entries where entry.form == .file {
            guard let source = build.files[entry.chunk] else { continue }
            guard let target = try? RelativePath.resolve(entry.path, in: root), let stored = identity(of: source), identity(of: target) == stored else { return false }
        }
        return true
    }

    private static func identity(of file: URL) -> [UInt64]? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
              let number = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value, let system = (attributes[.systemNumber] as? NSNumber)?.uint64Value else { return nil }
        return [system, number]
    }
}

enum RelativePath {
    static func resolve(_ path: String, in root: URL) throws(Reason) -> URL {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        guard !path.hasPrefix("/"), !parts.isEmpty, !parts.contains(where: { $0 == ".." || $0 == "." }) else {
            throw Reason.malformed.with(["path": path])
        }
        var url = root
        for part in parts {
            if let kind = try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType, kind == .typeSymbolicLink {
                throw Reason.malformed.with(["path": path])
            }
            url = url.appendingPathComponent(String(part))
        }
        return url
    }
}
