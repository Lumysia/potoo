#if os(iOS)
import BurrowCore
import PotooAppModel
import PotooBurrow
import PotooInterface
import SwiftUI

struct InGameFriendsView: View {
    let overlay: InGameOverlayModel
    @State var model: FriendsModel

    var body: some View {
        List {
            Group {
                if !model.otherChats.isEmpty {
                    Section("Chats") {
                        ForEach(model.otherChats) { chat in
                            NavigationLink(value: InGameOverlayModel.Page.chat(chat.id)) {
                                HStack {
                                    ChatRow(chat: chat)
                                    if let group = invitable(chat) { invitation(group) }
                                }
                            }
                            .accessibilityActions {
                                if let group = invitable(chat), overlay.canInvite(group) {
                                    AsyncButton("Invite") { await overlay.invite(group) }
                                }
                            }
                            .listRowSeparator(chat.id == model.otherChats.last?.id ? .hidden : .automatic, edges: .bottom)
                        }
                    }
                }
                ForEach(model.sections) { section in
                    Section(section.status.title) {
                        ForEach(section.rows) { row in
                            let person = InviteChat.person(PersonRef(row.person.id))
                            NavigationLink(value: InGameOverlayModel.Page.chat(row.scope)) {
                                FriendRowContent(row: row) { invitation(person) }
                            }
                            .accessibilityActions {
                                if overlay.canInvite(person) {
                                    AsyncButton("Invite") { await overlay.invite(person) }
                                }
                            }
                            .listRowSeparator(row.id == section.rows.last?.id ? .hidden : .automatic, edges: .bottom)
                        }
                    }
                }
                if overlay.hostedRoom == nil, model.hasAnyone {
                    Section {
                    } footer: {
                        Text("To invite friends, start this game with Play Together.")
                    }
                }
            }
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .reportsContentHeight(while: model.searchText.isEmpty)
        .sidebarSearch(text: $model.searchText)
        .overlay {
            if !model.hasAnyone, !model.searchText.isEmpty {
                ContentUnavailableView.search(text: model.searchText)
            } else if !model.hasAnyone {
                ContentUnavailableView("No Friends Yet", systemImage: "person.2", description: Text("Add a friend with their friend code to chat and play together."))
            }
        }
        .task { await overlay.refreshHostedRoom() }
        .task { await model.follow() }
    }

    private func invitable(_ chat: ChatListItem) -> InviteChat? {
        guard case .group(let id) = chat.id, model.groups.contains(where: { $0.id == chat.id }) else { return nil }
        return .group(GroupRef(id))
    }

    @ViewBuilder
    private func invitation(_ chat: InviteChat) -> some View {
        if overlay.invited.contains(chat) {
            Text("Invited")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        } else if overlay.canInvite(chat) {
            AsyncButton("Invite") { await overlay.invite(chat) }
                .secondaryButton()
                .buttonBorderShape(.capsule)
        }
    }
}
#endif
