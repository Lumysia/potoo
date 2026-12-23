import PotooAppModel
import PotooInterface
import SwiftUI

/// What the cheat editor was opened for: a new cheat, or one to change.
struct CheatEditing: Identifiable {
    let id = UUID()
    let replacing: Cheat?
    var draft: CheatDraft
}

/// Writes or changes one cheat: a name and its code, checked when saved.
struct CheatEditor: View {
    let model: CheatsModel
    private let replacing: Cheat?
    @State private var draft: CheatDraft
    @State private var problem: Reason?
    @Environment(\.dismiss) private var dismiss

    init(model: CheatsModel, editing: CheatEditing) {
        self.model = model
        replacing = editing.replacing
        _draft = State(initialValue: editing.draft)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $draft.name)
                        .controllerField()
                }
                Section {
                    ProseField(title: "Code", text: $draft.code)
                        .lineLimit(4...)
                        .font(.body.monospaced())
                        .controllerField()
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.characters)
                        .keyboardType(.asciiCapable)
                        #endif
                } header: {
                    Text("Code")
                } footer: {
                    if let problem {
                        Text(problem.message)
                            .foregroundStyle(Theme.failure)
                    } else {
                        Text("One instruction per line, as the game’s cheat sites write them: 8-digit hexadecimal words such as 04000000 00123456 0000270F. It applies to the version of the game on this device.")
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(replacing == nil ? "New Cheat" : "Edit Cheat")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    AsyncButton("Save") {
                        problem = await model.save(draft, replacing: replacing)
                        if problem == nil { dismiss() }
                    }
                    .defaultButton()
                    .controllerFocus(isInBar: true)
                    .disabled(draft.name.allSatisfy(\.isWhitespace) || draft.code.allSatisfy(\.isWhitespace))
                }
            }
        }
        .sheetSize()
    }
}
