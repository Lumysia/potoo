import BurrowCore
import PotooAppModel
import PotooInterface
import SwiftUI

struct PostAudienceRow: View {
    @Binding var audience: PostAudience
    let model: MomentsModel

    var body: some View {
        PageLink {
            PostAudienceView(audience: $audience, model: model)
        } label: {
            LabeledContent {
                PostAudienceName(audience: audience, model: model)
            } label: {
                Label("Who Can See This", systemImage: "person.2")
            }
        }
    }
}

struct PostAudienceName: View {
    let audience: PostAudience
    let model: MomentsModel

    var body: some View {
        switch audience {
        case .allFriends: Text("All Friends")
        case .allExcept(let people): Text("Friends except \(people.count)")
        case .only(let people): people.isEmpty ? Text("Nobody Yet") : Text("\(people.count) friends")
        case .group(let id): Text(verbatim: model.groupName(id) ?? "")
        }
    }
}

struct PostAudienceNote: View {
    let audience: PostAudience
    let model: MomentsModel

    var body: some View {
        switch audience {
        case .allFriends:
            Text("Your friends see this, with its likes and comments, for 30 days.")
        case .allExcept(let people):
            Text("Your friends see this, with its likes and comments, for 30 days. Not shown to: \(names(of: people))")
        case .only(let people) where people.isEmpty:
            Text("Choose at least one friend who can see this.")
        case .only(let people):
            Text("This is seen, with its likes and comments, for 30 days, and only by: \(names(of: people))")
        case .group(let id):
            Text("The members of \(model.groupName(id) ?? "") see this, with its likes and comments, for 30 days.")
        }
    }

    private func names(of people: Set<PersonID>) -> String {
        people.count > 5 ? String(localized: "\(people.count) friends") : model.names(of: people.sorted())
    }
}

private struct PostAudienceView: View {
    @Binding var audience: PostAudience
    let model: MomentsModel

    private var canLimit: Bool { model.devicesWithoutLimits.isEmpty }

    var body: some View {
        SettingsForm {
            Section {
                PostAudienceOption(isPicked: audience == .allFriends) {
                    audience = .allFriends
                } label: {
                    Text("All Friends")
                }
                Group {
                    PostFriendsLink(title: "All Friends Except…", choice: .excepted, audience: $audience)
                    PostFriendsLink(title: "Chosen Friends…", choice: .chosen, audience: $audience)
                }
                .disabled(!canLimit)
            } footer: {
                if canLimit {
                    Text("Friends you add later also see posts for all friends, but not posts for chosen friends.")
                } else {
                    Text("To leave friends out, update Potoo on \(model.devicesWithoutLimits.map(\.name).formatted(.list(type: .and))) and open it once. An older Potoo there would show the post to friends you add later.")
                }
            }
            if !model.postableGroups.isEmpty {
                Section("Groups") {
                    ForEach(model.postableGroups) { group in
                        PostAudienceOption(isPicked: audience == .group(group.id)) {
                            audience = .group(group.id)
                        } label: {
                            PickerRow(title: group.name) {
                                GroupAvatarView(group: group.id, photo: group.avatar, size: 32)
                            } subtitle: {
                                Text("\(group.members.count) members")
                            } accessory: {
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Who Can See This")
        .toolbarTitleDisplayMode(.inline)
        .task { await model.checkDevices() }
    }
}

private enum PostFriendsChoice {
    case excepted, chosen

    func people(in audience: PostAudience) -> Set<PersonID>? {
        switch (self, audience) {
        case (.excepted, .allExcept(let people)), (.chosen, .only(let people)): people
        default: nil
        }
    }

    func audience(of people: Set<PersonID>) -> PostAudience {
        switch self {
        case .excepted: people.isEmpty ? .allFriends : .allExcept(people)
        case .chosen: .only(people)
        }
    }
}

private struct PostFriendsLink: View {
    let title: LocalizedStringKey
    let choice: PostFriendsChoice
    @Binding var audience: PostAudience

    var body: some View {
        let picked = choice.people(in: audience)
        PageLink {
            PostFriendsPage(title: title, choice: choice, audience: $audience)
        } label: {
            HStack {
                Text(title)
                Spacer()
                if let picked {
                    Text(picked.count, format: .number)
                        .foregroundStyle(.secondary)
                    PickedMark()
                }
            }
        }
        .accessibilityAddTraits(picked == nil ? [] : .isSelected)
    }
}

private struct PostFriendsPage: View {
    let title: LocalizedStringKey
    let choice: PostFriendsChoice
    @Binding var audience: PostAudience

    private var picked: Set<PersonID> { choice.people(in: audience) ?? [] }

    var body: some View {
        FriendPicker {
        } row: { row in
            FriendChoiceRow(row: row, picked: Binding { picked } set: { audience = choice.audience(of: $0) })
        }
        .navigationTitle(title)
        .toolbarTitleDisplayMode(.inline)
        .pickedCount(picked.count)
    }
}

private struct PostAudienceOption<Label: View>: View {
    let isPicked: Bool
    let pick: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Button(action: pick) {
            HStack {
                label
                Spacer(minLength: 0)
                if isPicked { PickedMark() }
            }
        }
        .buttonStyle(.wholeArea)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
        .controllerFocus(action: pick)
    }
}

private struct PickedMark: View {
    var body: some View {
        Image(systemName: "checkmark")
            .fontWeight(.semibold)
            .foregroundStyle(.tint)
            .accessibilityHidden(true)
    }
}

struct PostReadersView: View {
    let moment: Moment
    let model: MomentsModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SettingsForm {
                Section {
                    ForEach(model.people(for: moment), id: \.self, content: row)
                } footer: {
                    if model.isForFriendsAddedLater(moment) {
                        Text("Friends you add later see it too.")
                    }
                }
                let leftOut = model.leftOut(of: moment)
                if !leftOut.isEmpty {
                    Section("Not Shown To") {
                        ForEach(leftOut, id: \.self, content: row)
                    }
                }
            }
            .navigationTitle("Who Can See This")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .defaultButton { dismiss() }
                }
            }
        }
        .sheetSize()
    }

    private func row(_ person: PersonID) -> some View {
        HStack(spacing: 12) {
            MomentAvatar(person: person, model: model, size: 32, opensProfile: false)
            Text(verbatim: model.name(of: person).text)
        }
        .accessibilityElement(children: .combine)
    }
}
