import Foundation
import PotooInterface

/// The files of one build, sorted by what each is.
package struct PSPPackages: Sendable {
    package struct Extra: Sendable {
        package var file: URL
        package var about: PSPFile
        package var place: String
    }

    package var file: URL
    package var game: PSPFile
    package var update: Extra?
    package var addons: [Extra] = []

    package var extras: [Extra] { [update].compactMap { $0 } + addons }

    package init(_ files: [(file: URL, about: PSPFile)], of title: TitleID) throws(Reason) {
        var games: [(file: URL, about: PSPFile)] = [], updates: [Extra] = []
        for (file, about) in files {
            guard about.title == title else { throw Reason.malformed.with(["source": file.lastPathComponent]) }
            switch about.part {
            case .game: games.append((file, about))
            case .update: updates.append(Extra(file: file, about: about, place: PSPGame.update))
            case .addon: addons.append(Extra(file: file, about: about, place: "\(PSPGame.addons)/\(addons.count)"))
            }
        }
        guard games.count == 1, updates.count <= 1 else { throw Reason.malformed.with(["packages": "\(files.count)"]) }
        (file, game) = games[0]
        update = updates.first
    }
}
