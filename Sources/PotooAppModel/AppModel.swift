import Foundation
import Observation
import PotooInterface

@Observable
public final class AppModel {
    public var section = AppSection.library
    public let library: LibraryModel

    public init(services: AppServices) {
        library = LibraryModel(services: services)
    }

    public func open(_ url: URL) {
        guard let route = try? AppRoute(url: url) else { return }
        open(route)
    }

    public func open(_ route: AppRoute) {
        switch route {
        case .section(let section): self.section = section
        }
    }

    public func run() async {
        await library.follow()
    }
}
