public enum BarItem: CaseIterable, Sendable {
    case downloads
    case addGame
    case newPost
    case newGroup
    case addFriend
    case toggleSidebar

    public var symbol: String {
        switch self {
        case .downloads: "arrow.down.circle"
        case .addGame: "plus"
        case .newPost: "square.and.pencil"
        case .newGroup: "person.3"
        case .addFriend: "person.badge.plus"
        case .toggleSidebar: "sidebar.left"
        }
    }
}
