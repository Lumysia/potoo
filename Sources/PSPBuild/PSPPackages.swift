import Foundation
import PotooBuildHost
import PotooInterface
import PotooPSP

/// The files of one build, sorted by what each is.
struct PSPPackages {
    struct Extra {
        var file: URL
        var about: PSPFile
        var place: String
    }

    var file: URL
    var game: PSPFile
    var update: Extra?
    var addons: [Extra] = []

    init(of job: EngineJob, with reader: URL) async throws(Reason) {
        let files = ((try? FileManager.default.contentsOfDirectory(at: job.packageFolder, includingPropertiesForKeys: nil)) ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }
        var games: [(file: URL, about: PSPFile)] = [], updates: [Extra] = []
        for file in files {
            let about = try await PSPFile.read(file, with: reader, art: job.workFolder.appending(path: "art", directoryHint: .isDirectory))
            guard about.code.flatMap(GamePlatform.psp.title) == job.manifest.title else { throw Reason.malformed.with(["source": file.lastPathComponent]) }
            switch about.part {
            case .base: games.append((file, about))
            case .update: updates.append(Extra(file: file, about: about, place: PSPGame.update))
            case .dlc: addons.append(Extra(file: file, about: about, place: "\(PSPGame.addons)/\(addons.count)"))
            }
        }
        guard games.count == 1, updates.count <= 1 else { throw Reason.malformed.with(["packages": "\(files.count)"]) }
        (file, game) = games[0]
        update = updates.first
    }
}
