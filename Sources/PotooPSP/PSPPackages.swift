import Foundation
import PotooInterface

/// The files of one game, sorted by what each is.
package struct PSPPackages: Sendable {
    package struct Package: Sendable {
        package var file: URL
        package var about: PSPFile

        package init(file: URL, about: PSPFile) {
            self.file = file
            self.about = about
        }
    }

    package var game: Package?
    package var update: Package?
    package var addons: [Package] = []

    package init(_ files: [Package], of title: TitleID) throws(Reason) {
        for package in files {
            guard package.about.title == title else { throw Reason.malformed.with(["source": package.file.lastPathComponent]) }
            switch package.about.part {
            case .game where game == nil: game = package
            case .update where update == nil: update = package
            case .addon: addons.append(package)
            case .game, .update: throw Reason.malformed.with(["packages": "\(files.count)"])
            }
        }
    }
}
