import PotooAppModel
import SwiftUI
import UniformTypeIdentifiers

struct ConsoleFilesView: View {
    let needsKeysOnly: Bool
    @State private var model: SystemFilesModel
    @State private var kind = Kind.keys
    @State private var isPicking = false
    @State private var isRemoving = false

    private enum Kind {
        case keys, systemSoftware
    }

    init(model: SystemFilesModel, needsKeysOnly: Bool = false) {
        self.needsKeysOnly = needsKeysOnly
        _model = State(initialValue: model)
    }

    var body: some View {
        SettingsForm {
            Section {
                LabeledContent("Console Keys") {
                    Text(model.state.hasKeys ? "Imported" : "Not Imported")
                }
                Button("Import Keys File…") { pick(.keys) }
                if model.state.hasKeys {
                    Button("Remove Keys", role: .destructive) { remove(.keys) }
                        .controllerFocus { remove(.keys) }
                }
            } footer: {
                Text("The keys file from your own console, usually named prod.keys, or a .zip file it’s in. Potoo keeps it on this device and uses it only to read system software and to build games on this Mac.")
            }
            if !needsKeysOnly { systemData }
        }
        .navigationTitle("Console Files")
        .task { await model.reload() }
        .fileImporter(isPresented: $isPicking, allowedContentTypes: kind == .systemSoftware ? [.folder, .zip] : [.item]) { result in
            guard case .success(let url) = result else { return }
            Task { await read(url) }
        }
        .question(isPresented: $isRemoving) {
            ChoiceList(id: "remove-\(kind)", title: kind == .keys ? Text("Remove the console keys from this device?") : Text("Remove the system data from this device?"), choices: [
                Choice(id: "remove", title: Text("Remove"), role: .destructive) { Task { await removeFiles() } },
            ], startsOnCancel: true)
        }
        .failureAlert($model.failure)
    }

    private var systemData: some View {
        Section {
            LabeledContent("System Data") {
                if model.isImporting {
                    ProgressView()
                } else if let version = model.state.systemVersion {
                    Text("Version \(version)")
                } else {
                    Text(model.state.hasSystemData ? "Imported" : "Not Imported")
                }
            }
            Button("Import System Software…") { pick(.systemSoftware) }
                .disabled(!model.state.hasKeys || model.isImporting)
            if model.state.hasSystemData {
                Button("Remove System Data", role: .destructive) { remove(.systemSoftware) }
                    .controllerFocus { remove(.systemSoftware) }
                    .disabled(model.isImporting)
            }
        } footer: {
            Text("Choose the folder or .zip file that holds your console’s system software. Games read Mii characters and other system data from it. It stays on this device.")
        }
    }

    private func pick(_ kind: Kind) {
        self.kind = kind
        isPicking = true
    }

    private func remove(_ kind: Kind) {
        self.kind = kind
        isRemoving = true
    }

    private func removeFiles() async {
        switch kind {
        case .keys: await model.removeKeys()
        case .systemSoftware: await model.removeSystemData()
        }
    }

    private func read(_ url: URL) async {
        let opened = url.startAccessingSecurityScopedResource()
        defer { if opened { url.stopAccessingSecurityScopedResource() } }
        switch kind {
        case .keys: await model.importKeys(from: url)
        case .systemSoftware: await model.importSystemData(from: url)
        }
    }
}
