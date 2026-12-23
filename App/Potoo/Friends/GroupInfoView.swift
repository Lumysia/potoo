import BurrowCore
import PotooAppModel
import PotooInterface
import SwiftUI

/// A group's page, made like a person's: its picture and name with the members counted, Message,
/// Add and Mute as round buttons, then what an admin can change, who is in it with which role,
/// and the way out.
struct GroupInfoView: View {
    @State var model: GroupInfoModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var isAddingPeople = false
    @State private var isLeaving = false
    @State private var isPhotoRejected = false
    @State private var shownMember: BurrowCore.PersonID?
    @State private var removing: GroupMemberRow?

    init(id: BurrowCore.GroupID, friends: FriendsModel, pictures: Pictures) {
        _model = State(initialValue: GroupInfoModel(id: id, friends: friends, pictures: pictures))
    }

    var body: some View {
        NavigationStack {
            SettingsForm {
                if let group = model.group {
                    ProfileTop(name: group.name) {
                        GroupAvatarView(group: group.id, photo: group.avatar, size: 96)
                    } details: {
                        Text("\(group.members.count) members")
                    } actions: {
                        ProfileAction(title: "Message", systemImage: "message.fill") {
                            if app.friendsDestination == .chat(model.scope) {
                                dismiss()
                            } else {
                                app.friendsDestination = .chat(model.scope)
                            }
                        }
                        if model.permissions.canAdd, !model.candidates.isEmpty {
                            ProfileAction(title: "Add", systemImage: "person.badge.plus") { isAddingPeople = true }
                        }
                        MuteAction(isMuted: group.isMuted) { await model.friends.setMuted($0, in: model.scope) }
                    }
                    if model.permissions.canEdit {
                        editing(group)
                    }
                    members(of: group)
                    Section {
                        Button("Leave Group", role: .destructive) { isLeaving = true }
                            .controllerFocus { isLeaving = true }
                    } footer: {
                        if model.isOnlyAdmin {
                            Text("You’re the only admin. Make someone else an admin first, or nobody will be able to rename the group or change who is in it.")
                        }
                    }
                    .formRowButtons()
                }
            }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .defaultButton { dismiss() }
                        .controllerFocus(isInBar: true) { dismiss() }
                }
            }
            .navigationDestination(item: $shownMember) { person in
                FriendProfilePage(person: PotooInterface.PersonID(person.description))
                    .controllerBack()
            }
            .sheet(isPresented: $isAddingPeople) {
                AddPeopleView(model: model)
                    .sheetSize()
            }
            .question(isPresented: $isLeaving) { leaving }
            .question(removing.map(removal)) { removing = nil }
            .question(isPresented: $isPhotoRejected, style: .alert) { Self.photoRejected }
            .failureAlert(model.friends.failure, covered: isAddingPeople) { model.friends.failure = nil }
            .onChange(of: model.group == nil) { _, left in
                if left { dismiss() }
            }
            .onChange(of: app.friendsDestination) { dismiss() }
        }
    }

    private var leaving: ChoiceList {
        ChoiceList(id: "leave", title: Text("Leave \(model.group?.name ?? "")?"), message: Text("You stop getting its messages, and its members see that you left."), choices: [
            Choice(id: "leave", title: Text("Leave Group"), role: .destructive) {
                Task {
                    guard await model.friends.leave(model.id) else { return }
                    if app.friendsDestination == .chat(model.scope) { app.friendsDestination = nil }
                }
            },
        ], startsOnCancel: true)
    }

    private func removal(_ member: GroupMemberRow) -> ChoiceList {
        ChoiceList(id: "remove-\(member.person)", title: Text("Remove \(member.name.text)?"), message: Text("They stop getting the group’s messages. You can add them again later."), choices: [
            Choice(id: "remove", title: Text("Remove from Group"), role: .destructive) { Task { await model.remove(member.person) } },
        ], startsOnCancel: true)
    }

    private static var photoRejected: ChoiceList {
        ChoiceList(id: "photo-rejected", title: Text("Couldn’t Use This Photo"), message: Text("Choose another photo."), choices: [], startsOnCancel: true, cancelTitle: Text("OK"))
    }

    private func editing(_ group: ChatGroup) -> some View {
        Section {
            NameField(title: "Name", placeholder: group.name, stored: group.name) { await model.rename(to: $0) }
            PhotoChooser { image in
                guard let image, let photo = await model.photo(from: image) else {
                    isPhotoRejected = true
                    return
                }
                await model.setPhoto(photo)
            }
            if group.avatar != nil {
                AsyncButton("Remove Photo", role: .destructive) { await model.removePhoto() }
                    .controllerFocus()
            }
        } footer: {
            Text("Everyone in the group sees its name and photo.")
        }
        .formRowButtons()
    }

    private func members(of group: ChatGroup) -> some View {
        Section {
            ForEach(model.members) { member in
                MemberRow(member: member, permissions: model.permissions) { role in
                    await model.setRole(role, of: member.person)
                } show: {
                    shownMember = member.person
                } remove: {
                    removing = member
                }
            }
            if model.permissions.canAdd, !model.candidates.isEmpty {
                Button { isAddingPeople = true } label: {
                    Label {
                        Text("Add People")
                    } icon: {
                        Image(systemName: "plus")
                            .font(.body.weight(.semibold))
                            .frame(width: MemberRow.pictureSide, height: MemberRow.pictureSide)
                            .background(.tint.opacity(0.15), in: .circle)
                    }
                }
                .controllerFocus { isAddingPeople = true }
                .formRowButtons()
            }
        } header: {
            Text("\(group.members.count) members")
        }
    }
}

extension GroupRole {
    var title: LocalizedStringKey {
        switch self {
        case .admin: "Admin"
        case .inviter: "Can Add People"
        case .member: "Member"
        case .reader: "Can Only Read"
        }
    }
}

/// One member: picture, name and role. A tap opens the person's page; for an admin it opens a
/// menu with the page, the role to give and the way to take them out, the same menu a long
/// press or a right click shows, and a swipe takes them out too. The Mac draws a menu's label as
/// a bare title, so there a click opens the page and the menu sits behind a "⋯" at the end.
private struct MemberRow: View {
    let member: GroupMemberRow
    let permissions: GroupPermissions
    let setRole: (GroupRole) async -> Void
    let show: () -> Void
    let remove: () -> Void
    @Environment(PlayersModel.self) private var players

    static let pictureSide: CGFloat = 36

    var body: some View {
        if permissions.canManage(member) {
            managed
                .controllerOpens(choices)
                .contextMenu { menu }
                .swipeActions {
                    Button("Remove", systemImage: "person.badge.minus", action: remove)
                        .tint(Theme.destructive)
                }
        } else if member.known != nil, !member.isMe {
            Button(action: show) { label.contentShape(.rect) }
                .buttonStyle(.plain)
                .controllerFocus(action: show)
        } else {
            label
        }
    }

    @ViewBuilder
    private var managed: some View {
        #if os(macOS)
        HStack {
            if member.known != nil {
                Button(action: show) { label.contentShape(.rect) }
                    .buttonStyle(.plain)
            } else {
                label
            }
            Spacer(minLength: 8)
            Menu { menu } label: {
                Label("More", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
            }
            .bareMenu()
            .fixedSize()
        }
        #else
        Menu { menu } label: { label.contentShape(.rect) }
            .bareMenu()
        #endif
    }

    @ViewBuilder
    private var menu: some View {
        if member.known != nil {
            Button("Profile", systemImage: "person.crop.circle", action: show)
        }
        Picker("Role", selection: Binding(get: { member.role }, set: { role in Task { await setRole(role) } })) {
            ForEach(GroupRole.allCases.reversed(), id: \.self) { role in
                Text(role.title).tag(role)
            }
        }
        .pickerStyle(.inline)
        Button("Remove from Group", systemImage: "person.badge.minus", role: .destructive, action: remove)
    }

    /// The menu's choices, as a controller's menu panel shows them.
    private var choices: ChoiceList {
        let profile = member.known == nil ? [] : [Choice(id: "profile", title: Text("Profile"), systemImage: "person.crop.circle", perform: show)]
        let roles = GroupRole.allCases.reversed().map { role in
            Choice(id: "\(role)", title: Text(role.title), isChecked: member.role == role) { Task { await setRole(role) } }
        }
        return ChoiceList(id: "member-\(member.person)", title: Text(verbatim: member.name.text), sections: [
            profile + roles,
            [Choice(id: "remove", title: Text("Remove from Group"), systemImage: "person.badge.minus", role: .destructive, perform: remove)],
        ])
    }

    private var label: some View {
        HStack(spacing: 12) {
            picture
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: member.name.text)
                    .foregroundStyle(.primary)
                Text(member.role.title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if permissions.canManage(member) || (member.known != nil && !member.isMe) {
                Image(systemName: permissions.canManage(member) ? "ellipsis" : "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var picture: some View {
        if let known = member.known {
            PersonAvatarView(person: known, size: Self.pictureSide)
        } else {
            PlayerAvatarView(avatar: member.isMe ? players.active?.avatar ?? .derived(of: member.person) : .derived(of: member.person), size: Self.pictureSide)
        }
    }
}

/// The friends who aren't in the group yet, to pick and add as members.
private struct AddPeopleView: View {
    let model: GroupInfoModel
    @Environment(\.dismiss) private var dismiss
    @State private var picked: Set<BurrowCore.PersonID> = []

    var body: some View {
        NavigationStack {
            SettingsForm {
                Section {
                    PeoplePicker(people: model.candidates, picked: $picked)
                }
            }
            .navigationTitle("Add People")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .controllerFocus(isInBar: true) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    AsyncButton("Add") {
                        if await model.add(picked) { dismiss() }
                    }
                    .defaultButton()
                    .disabled(picked.isEmpty)
                    .controllerFocus(isInBar: true)
                }
            }
            .failureAlert(model.friends.failure) { model.friends.failure = nil }
        }
    }
}
