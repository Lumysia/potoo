import PotooAppModel
import SwiftUI
import BurrowCore

struct NewGroupView: View {
    let model: FriendsModel
    let open: (Scope) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var members: Set<BurrowCore.PersonID> = []

    var body: some View {
        NavigationStack {
            SettingsForm {
                Section {
                    TextField("Group Name", text: $name)
                        .submitLabel(.done)
                }
                Section("Members") {
                    PeoplePicker(people: model.groupCandidates, picked: $members)
                }
            }
            .failureAlert(model.failure) { model.failure = nil }
            .navigationTitle("New Group")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    AsyncButton("Create") {
                        if let scope = await model.createGroup(named: name, with: members) {
                            open(scope)
                            dismiss()
                        }
                    }
                    .defaultButton()
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || members.isEmpty)
                }
            }
        }
    }
}

/// Friends to pick from, each a row that a tap ticks or unticks.
struct PeoplePicker: View {
    let people: [Person]
    @Binding var picked: Set<BurrowCore.PersonID>

    var body: some View {
        ForEach(people) { person in
            Button {
                if picked.contains(person.id) { picked.remove(person.id) } else { picked.insert(person.id) }
            } label: {
                HStack(spacing: 12) {
                    PersonAvatarView(person: person, size: 32)
                    Text(verbatim: person.displayName)
                        .foregroundStyle(.primary)
                    Spacer()
                    if picked.contains(person.id) {
                        Image(systemName: "checkmark")
                            .foregroundStyle(.tint)
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(picked.contains(person.id) ? .isSelected : [])
        }
    }
}
