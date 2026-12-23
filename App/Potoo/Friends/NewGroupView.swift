import BurrowCore
import PotooAppModel
import SwiftUI

struct NewGroupView: View {
    let model: FriendsModel
    let open: (Scope) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var members: Set<PersonID> = []

    init(model: FriendsModel, name: String = "", open: @escaping (Scope) -> Void) {
        self.model = model
        self.open = open
        _name = State(initialValue: name)
    }

    var body: some View {
        NavigationStack {
            SettingsForm {
                Section {
                    TextField("Group Name", text: $name)
                        .submitLabel(.done)
                        .controllerField()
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
                        .controllerFocus(isInBar: true) { dismiss() }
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
                    .controllerFocus(isInBar: true)
                }
            }
        }
    }
}

struct PeoplePicker: View {
    let people: [Person]
    @Binding var picked: Set<PersonID>

    var body: some View {
        ForEach(people) { person in
            Button {
                toggle(person)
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
            .controllerFocus { toggle(person) }
        }
    }

    private func toggle(_ person: Person) {
        if picked.contains(person.id) { picked.remove(person.id) } else { picked.insert(person.id) }
    }
}
