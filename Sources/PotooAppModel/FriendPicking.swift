import BurrowCore
import PotooBurrow

extension FriendsModel {
    public func sections(without hidden: Set<PersonID>) -> [FriendSection] {
        guard !hidden.isEmpty else { return sections }
        return sections.compactMap { section in
            let rows = section.rows.filter { !hidden.contains($0.id) }
            return rows.isEmpty ? nil : FriendSection(status: section.status, rows: rows)
        }
    }

    public var groups: [ChatListItem] {
        let directory = burrow.friends.directory
        return otherChats.filter { chat in
            guard case .group(let id) = chat.id, let group = directory.groups[id] else { return false }
            return !group.isOutdated && group.myRole.map { $0 >= .member } == true
        }
    }

    public var isSearching: Bool { !searchText.allSatisfy(\.isWhitespace) }
}
