import PotooAppModel
import SwiftUI
import UniformTypeIdentifiers

struct AddGameFilesView: View {
    @State private var model: AddGameModel
    @Environment(\.dismiss) private var dismiss

    init(model: AddGameModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        NavigationStack {
            ContentUnavailableView {
                Label("Add from File", systemImage: "doc.badge.plus")
            } description: {
                AddGameFilesText()
            } actions: {
                AddGameFilesButton(model: model) { dismiss() }
                    .buttonStyle(.borderedProminent)
            }
            .navigationTitle("Add Game")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .addingFailure(of: model)
        }
    }
}

extension View {
    /// Says why a game couldn't be added, with the way to game signing where that is what is missing.
    func addingFailure(of model: AddGameModel) -> some View { modifier(AddingFailure(model: model)) }
}

private struct AddingFailure: ViewModifier {
    @Bindable var model: AddGameModel
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content.question($model.failure, style: .alert) { reason in
            let needsSigning = reason.asksForCertificate && app.gameSigning != nil
            return ChoiceList.failure(Text(reason.message), choices: needsSigning ? [Choice(id: "signing", title: Text("Set Up Game Signing")) { app.present(.gameSigning) }] : [])
        }
    }
}

struct AddGameFilesText: View {
    var body: some View {
        Text("Choose a game you have as a file. You can choose its update and add-ons together with it, or add them the same way later.")
    }
}

struct AddGameFilesButton: View {
    let model: AddGameModel
    let added: () -> Void
    @State private var isChoosing = false

    private var types: [UTType] { model.fileEndings.compactMap { UTType(filenameExtension: $0) } }

    var body: some View {
        Button(action: choose) {
            if model.isTakingFiles {
                HStack {
                    ProgressView()
                    Text("Reading the Files…")
                }
            } else {
                Text("Choose Files…")
            }
        }
        .controllerFocus(shape: .capsule, action: choose)
        .disabled(model.isTakingFiles)
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: types, allowsMultipleSelection: true) { result in
            guard case .success(let files) = result else { return }
            Task {
                let opened = files.filter { $0.startAccessingSecurityScopedResource() }
                defer { for file in opened { file.stopAccessingSecurityScopedResource() } }
                if await model.add(files) { added() }
            }
        }
    }

    private func choose() { isChoosing = true }
}
