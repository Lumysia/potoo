import PotooAppModel
import SwiftUI
import UniformTypeIdentifiers

extension View {
    /// Says why a game couldn't be added, with the way to game signing where that is what is missing.
    func addingFailure(of files: GameFilesModel, inFront: Bool) -> some View { modifier(AddingFailure(files: files, inFront: inFront)) }
}

private struct AddingFailure: ViewModifier {
    let files: GameFilesModel
    let inFront: Bool
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content.question(Binding(get: { inFront ? files.failure : nil }, set: { if inFront { files.failure = $0 } }), style: .alert) { reason in
            let needsSigning = reason.asksForCertificate && app.gameSigning != nil
            return ChoiceList.failure(reason, choices: needsSigning ? [Choice(id: "signing", title: Text("Set Up Game Signing")) { app.present(.gameSigning) }] : [])
        }
    }
}

struct AddGameFilesText: View {
    var body: some View {
        Text("Choose a game you have as a file. You can choose its update and add-ons together with it, or add them the same way later.")
    }
}

/// Only on a device that can prepare games by itself: ask `GameFilesModel.endings` first. The sheet
/// it was used in closes once the game is added.
struct AddGameFilesButton: View {
    @Environment(AppModel.self) private var app
    @State private var isChoosing = false

    private var files: GameFilesModel { app.gameFiles }

    private var types: [UTType] { files.endings.compactMap { UTType(filenameExtension: $0) } }

    var body: some View {
        Button(action: choose) {
            if files.isTakingFiles {
                HStack {
                    ProgressView()
                    Text("Reading the Files…")
                }
            } else {
                Text("Add Game from Files…")
            }
        }
        .controllerFocus(shape: .capsule, action: choose)
        .disabled(files.isTakingFiles)
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: types, allowsMultipleSelection: true) { result in
            guard case .success(let chosen) = result else { return }
            let sheet = app.presented
            Task {
                let opened = chosen.filter { $0.startAccessingSecurityScopedResource() }
                defer { for file in opened { file.stopAccessingSecurityScopedResource() } }
                if await files.add(chosen), let sheet { app.dismiss(sheet) }
            }
        }
    }

    private func choose() { isChoosing = true }
}
