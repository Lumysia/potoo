import Foundation
import PotooInterface
import PotooParts
import PotooSigning

enum Placement {
    static let joinedPipelines = "pipelines"

    static func place(_ build: InstalledBuild, signer: DeviceSigner) throws(Reason) {
        let parts = try PartList(engineData: build.artifact.engineData)
        let manager = FileManager.default
        let root = build.folder.standardizedFileURL
        try parts.lay(build, in: root)
        let listed = Set(parts.entries.map(\.chunk))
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
