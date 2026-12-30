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
            FriendPicker {
                TextField("Group Name", text: $name)
                    .submitLabel(.done)
                    .controllerField()
            } row: { row in
                FriendChoiceRow(row: row, picked: $members)
            }
            .failureAlert(model.failure) { model.failure = nil }
            .navigationTitle("New Group")
            .pickedCount(members.count)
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
