import PotooAppModel
import SwiftUI

extension AppSection {
    var title: LocalizedStringKey {
        switch self {
        case .home: "Home"
        case .friends: "Friends"
        case .activity: "Activity"
        case .library: "Library"
        }
    }

    var systemImage: String {
        switch self {
        case .home: "house.fill"
        case .friends: "person.2.fill"
        case .activity: "text.bubble.fill"
        case .library: "square.grid.2x2.fill"
        }
    }
}
