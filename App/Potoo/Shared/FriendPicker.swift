import BurrowCore
import PotooAppModel
import PotooInterface
import SwiftUI

struct FriendPicker<Top: View, Row: View, GroupRow: View>: View {
    private let hidden: Set<PersonID>
    private let ownName: String?
    private let showsGroups: Bool
    private let top: Top
    private let row: (FriendRow) -> Row
    private let group: (ChatListItem) -> GroupRow
    @Environment(AppModel.self) private var app

    /// `ownName` is the title of a row in `top` that a search can find too.
    init(without hidden: Set<PersonID> = [], ownName: String? = nil, @ViewBuilder top: () -> Top, @ViewBuilder row: @escaping (FriendRow) -> Row, @ViewBuilder group: @escaping (ChatListItem) -> GroupRow) {
        self.hidden = hidden
        self.ownName = ownName
        self.top = top()
        self.row = row
        self.group = group
        showsGroups = GroupRow.self != EmptyView.self
    }

    var body: some View {
        if let burrow = app.identity.burrow {
            FriendPickerList(friends: app.friends(on: burrow), hidden: hidden, ownName: ownName, showsGroups: showsGroups, top: top, row: row, group: group)
        } else if !app.identity.isSettled {
            IdentityOpening(identity: app.identity)
        } else {
            ContentUnavailableView("No Friends Yet", systemImage: "person.2", description: Text("Add a friend with their friend code to chat and play together."))
        }
    }
}

extension FriendPicker where GroupRow == EmptyView {
    init(without hidden: Set<PersonID> = [], @ViewBuilder top: () -> Top, @ViewBuilder row: @escaping (FriendRow) -> Row) {
        self.init(without: hidden, top: top, row: row) { _ in EmptyView() }
    }
}

private struct FriendPickerList<Top: View, Row: View, GroupRow: View>: View {
    @State var friends: FriendsModel
    let hidden: Set<PersonID>
    let ownName: String?
    let showsGroups: Bool
    let top: Top
    let row: (FriendRow) -> Row
    let group: (ChatListItem) -> GroupRow

    var body: some View {
        let sections = friends.sections(without: hidden)
        let groups = showsGroups ? friends.groups : []
        List {
            Group {
                top
                if !groups.isEmpty {
                    Section("Groups") {
                        ForEach(groups, content: group)
                    }
                }
                ForEach(sections) { section in
                    Section(section.status.title) {
                        ForEach(section.rows, content: row)
                    }
                }
                if sections.isEmpty, groups.isEmpty {
                    nobody
                        .frame(maxWidth: .infinity)
                        .listRowSeparator(.hidden)
                }
            }
            .listRowBackground(Color.clear)
            .listSectionSeparator(.hidden)
        }
        .listStyle(.plain)
        .reportsContentHeight(while: !friends.isSearching)
        .environment(\.pickerQuery, SearchQuery(friends.searchText))
        .pickerSearch(text: $friends.searchText)
        .task { await friends.follow() }
    }

    @ViewBuilder
    private var nobody: some View {
        if friends.isSearching {
            if !SearchQuery(friends.searchText).matches(ownName) {
                ContentUnavailableView.search(text: friends.searchText)
            }
        } else if !hidden.isEmpty, !friends.people.isEmpty {
            ContentUnavailableView("No Friends Left to Add", systemImage: "person.2", description: Text("All of your friends are already in this group."))
        } else {
            ContentUnavailableView("No Friends Yet", systemImage: "person.2", description: Text("Add a friend with their friend code to chat and play together."))
        }
    }
}

extension EnvironmentValues {
    @Entry var pickerQuery = SearchQuery("")
}

struct FriendPickerRow<Accessory: View>: View {
    let row: FriendRow
    @ViewBuilder let accessory: Accessory

    var body: some View {
        PickerRow(title: row.person.displayName) {
            PersonAvatarView(person: row.person, size: 40, showsPresence: true)
        } subtitle: {
            if let playing = row.playing {
                PlayingLine(playing: playing)
            } else {
                PresenceText(presence: row.person.presence)
            }
        } accessory: {
            accessory
        }
    }
}

struct GroupPickerRow<Accessory: View>: View {
    let chat: ChatListItem
    @ViewBuilder let accessory: Accessory
    @Environment(AppModel.self) private var app

    var body: some View {
        PickerRow(title: chat.title.text) {
            ChatAvatarView(scope: chat.id, size: 40)
        } subtitle: {
            if case .group(let id) = chat.id, let group = app.identity.burrow?.friends.directory.groups[id] {
                Text("\(group.members.count) members")
            }
        } accessory: {
            accessory
        }
    }
}

struct PickerRow<Avatar: View, Subtitle: View, Accessory: View>: View {
    let title: String
    @ViewBuilder let avatar: Avatar
    @ViewBuilder let subtitle: Subtitle
    @ViewBuilder let accessory: Accessory

    var body: some View {
        HStack(spacing: 12) {
            avatar
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .font(.headline)
                subtitle
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            accessory
        }
    }
}

struct FriendChoiceRow: View {
    let row: FriendRow
    @Binding var picked: Set<PersonID>

    private var isPicked: Bool { picked.contains(row.id) }

    var body: some View {
        Button(action: toggle) {
            FriendPickerRow(row: row) {
                Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(isPicked ? Color.accentColor : .secondary)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(.wholeArea)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
        .controllerFocus(action: toggle)
    }

    private func toggle() {
        if isPicked { picked.remove(row.id) } else { picked.insert(row.id) }
    }
}

extension View {
    func pickedCount(_ count: Int) -> some View {
        navigationSubtitle(count == 0 ? Text(verbatim: "") : Text("\(count) selected"))
    }

    func pickerSearch(text: Binding<String>) -> some View {
        #if os(iOS)
        searchable(text: text, placement: .navigationBarDrawer(displayMode: .always))
        #else
        sidebarSearch(text: text)
        #endif
    }
}
