#if os(iOS)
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
                                ChatRow(chat: chat)
                            }
                            .listRowSeparator(chat.id == model.otherChats.last?.id ? .hidden : .automatic, edges: .bottom)
                        }
                    }
                }
                ForEach(model.sections) { section in
                    Section(section.status.title) {
                        ForEach(section.rows) { row in
                            let person = PersonRef(row.person.id)
                            NavigationLink(value: InGameOverlayModel.Page.chat(row.scope)) {
                                friend(row, person)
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
                ContentUnavailableView("No Friends Yet", systemImage: "person.2")
            }
        }
        .task { await overlay.refreshHostedRoom() }
        .task { await model.follow() }
    }

    private func friend(_ row: FriendRow, _ person: PersonRef) -> some View {
        FriendRowContent(row: row) {
            if overlay.invited.contains(person) {
                Text("Invited")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if overlay.canInvite(person) {
                AsyncButton("Invite") { await overlay.invite(person) }
                    .secondaryButton()
                    .buttonBorderShape(.capsule)
            }
        }
    }
}
#endif
