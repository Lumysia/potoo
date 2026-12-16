#if os(iOS)
import PotooAppModel
import PotooInterface
import SwiftUI

/// Friends inside the in-game menu: who is around, each row opening the chat with them in the
/// same panel, and while this device hosts the game's room, Invite beside those not in it.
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
                                ChatRow(chat: chat, person: model.person(in: chat.id))
                            }
                            .listRowSeparator(chat.id == model.otherChats.last?.id ? .hidden : .automatic, edges: .bottom)
                        }
                    }
                }
                ForEach(model.sections) { section in
                    Section(section.status.title) {
                        ForEach(section.rows) { row in
                            let person = PotooInterface.PersonID(row.person.id.description)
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
        .reportsContentHeight()
        .overlay {
            if !model.hasAnyone {
                ContentUnavailableView("No Friends Yet", systemImage: "person.2")
            }
        }
        .task { await overlay.refreshHostedRoom() }
        .task { await model.follow() }
    }

    private func friend(_ row: FriendRow, _ person: PotooInterface.PersonID) -> some View {
        HStack(spacing: 12) {
            PersonAvatarView(person: row.person, size: 40, showsPresence: true)
            FriendSummary(row: row)
            Spacer()
            if overlay.invited.contains(person) {
                Text("Invited")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if overlay.canInvite(person) {
                AsyncButton("Invite") { await overlay.invite(person) }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
            } else {
                RowTrailing(chat: row.chat)
            }
        }
    }
}
#endif
