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
                    ForEach(model.groupCandidates) { person in
                        Button {
                            if members.contains(person.id) { members.remove(person.id) } else { members.insert(person.id) }
                        } label: {
                            HStack(spacing: 12) {
                                PersonAvatarView(person: person, size: 32)
                                Text(verbatim: person.displayName)
                                    .foregroundStyle(.primary)
                                Spacer()
                                if members.contains(person.id) {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(.tint)
                                }
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(members.contains(person.id) ? .isSelected : [])
                    }
                }
            }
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
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || members.isEmpty)
                }
            }
        }
    }
}
