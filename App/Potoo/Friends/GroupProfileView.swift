import BurrowCore
import PotooAppModel
import SwiftUI

/// A group's info: its name, which an admin can change, whether it is muted, who is in it, and
/// the way out.
struct GroupProfileView: View {
    let id: BurrowCore.GroupID
    @State var model: FriendsModel
    @Environment(AppModel.self) private var app
    @Environment(PlayersModel.self) private var players
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var isRenaming = false
    @State private var isLeaving = false
    @State private var isMuting = false

    private var directory: FriendDirectory { model.burrow.friends.directory }

    var body: some View {
        NavigationStack {
            SettingsForm {
                if let group = directory.groups[id], group.myRole != nil {
                    Section {
                        VStack(spacing: 8) {
                            ChatAvatarView(title: .group(group.name), person: nil, size: 88)
                            Text(verbatim: group.name)
                                .font(.title2.bold())
                                .multilineTextAlignment(.center)
                            if group.myRole == .admin {
                                Button("Rename") {
                                    name = group.name
                                    isRenaming = true
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                    }
                    Section {
                        Toggle("Mute", isOn: Binding(get: { group.isMuted }, set: { muted in
                            isMuting = true
                            Task {
                                await model.setMuted(muted, in: id)
                                isMuting = false
                            }
                        }))
                        .disabled(isMuting)
                    }
                    Section("Members") {
                        ForEach(group.members, id: \.person) { member in
                            HStack(spacing: 12) {
                                avatar(for: member.person)
                                Text(verbatim: directory.name(of: member.person).text)
                                Spacer()
                                if member.role == .admin {
                                    Text("Admin").font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    Section {
                        Button("Leave Group", role: .destructive) { isLeaving = true }
                            .confirmationDialog("Leave Group?", isPresented: $isLeaving, titleVisibility: .visible) {
                                AsyncButton("Leave Group", role: .destructive) {
                                    guard await model.leave(id) else { return }
                                    dismiss()
                                    if app.friendsDestination == .chat(.group(id)) { app.friendsDestination = nil }
                                }
                            }
                    }
                }
            }
            .navigationTitle("Group Info")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("Rename", isPresented: $isRenaming) {
                TextField("Group Name", text: $name)
                Button("Cancel", role: .cancel) {}
                Button("Save") { Task { _ = await model.rename(id, to: name) } }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .failureAlert(model.failure) { model.failure = nil }
            .onChange(of: directory.groups[id]?.myRole) { _, role in
                if role == nil { dismiss() }
            }
        }
    }

    @ViewBuilder
    private func avatar(for person: BurrowCore.PersonID) -> some View {
        if person == directory.me, let me = players.active {
            PlayerAvatarView(avatar: me.avatar, size: 36).clipShape(.circle)
        } else if let known = directory.person(person) {
            PersonAvatarView(person: known, size: 36)
        } else {
            PlayerAvatarView(avatar: .derived(of: person), size: 36).clipShape(.circle)
        }
    }
}
