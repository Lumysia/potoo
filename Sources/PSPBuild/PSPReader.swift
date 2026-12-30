import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface
import PotooPSP

/// The engine's own reader, a program of its release.
struct PSPReader {
    let program: URL

    func read(_ file: URL, art: URL) async throws(Reason) -> PSPFile {
        try FileManager.default.createDirectory(at: art, withIntermediateDirectories: true, reason: "art")
        return try PSPFile(said: Data(try await Tool.output(program.path, [file.path, art.path], environment: PSPConfig.environment).utf8))
    }

    func unpack(_ file: URL, to folder: URL) async throws(Reason) {
        _ = try await Tool.output(program.path, ["--unpack", file.path, folder.path], environment: PSPConfig.environment)
    }

    func packages(of job: EngineJob) async throws(Reason) -> PSPPackages {
        let files = ((try? FileManager.default.contentsOfDirectory(at: job.packageFolder, includingPropertiesForKeys: nil)) ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }
        var read: [PSPPackages.Package] = []
        for file in files {
            read.append(PSPPackages.Package(file: file, about: try await self.read(file, art: job.workFolder.appending(path: "art", directoryHint: .isDirectory))))
        }
        return try PSPPackages(read, of: job.manifest.title)
    }
}

extension SourceDescription {
    init?(_ file: PSPFile, art: URL) {
        guard let title = file.title else { return nil }
        let kind: Kind = switch file.part {
        case .game: .base
        case .update: .update
        case .addon: .dlc
        }
        self.init(
            title: title, kind: kind, version: PSPFile.number(file.version), covers: file.covers(in: art), banner: file.part == .game ? file.banner(in: art) : nil,
            displayVersion: file.part == .addon ? nil : file.version, names: file.part == .update ? [:] : file.names
        )
    }
}
