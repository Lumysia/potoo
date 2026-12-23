import SwiftUI

struct NameField: View {
    let title: LocalizedStringKey
    let placeholder: String
    let stored: String
    let save: (String) async -> Bool
    @State private var text = ""
    @State private var saving: String?
    @FocusState private var isFocused: Bool

    var body: some View {
        LabeledContent(title) {
            TextField(title, text: $text, prompt: Text(verbatim: placeholder))
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .submitLabel(.done)
                .focused($isFocused)
                .onSubmit(keep)
                .controllerField($isFocused)
        }
        .onAppear { text = stored }
        .onDisappear(perform: keep)
        .onChange(of: isFocused) { _, focused in
            if !focused { keep() }
        }
        .onChange(of: stored) { _, new in
            if !isFocused { text = new }
        }
    }

    private func keep() {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name != stored, name != saving else { return }
        saving = name
        Task {
            if !(await save(name)) { text = stored }
            saving = nil
        }
    }
}
