import PotooAppModel
import SwiftUI
import UniformTypeIdentifiers

/// The files of the player's own console: its keys, and the system data games read.
struct ConsoleFilesView: View {
    @State private var model: SystemFilesModel
    @State private var kind = Kind.keys
    @State private var isPicking = false
    @State private var isRemoving = false

    private enum Kind {
        case keys, systemSoftware
    }

    private let amiibo: AmiiboModel?

    init(model: SystemFilesModel, amiibo: AmiiboModel?) {
        _model = State(initialValue: model)
        self.amiibo = amiibo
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
                }
            } footer: {
                Text("The keys file from your own console, usually named prod.keys. Potoo keeps it on this device and uses it only to read system software.")
            }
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
                        .disabled(model.isImporting)
                }
            } footer: {
                Text("Choose the folder that holds your console’s system software. Games read Mii characters and other system data from it. It stays on this device.")
            }
            if let amiibo {
                Section {
                    NavigationLink("amiibo") { AmiiboView(model: amiibo) }
                } footer: {
                    Text("Your amiibo for every game. In a game, choose Scan Amiibo in its menu to use one.")
                }
            }
        }
        .navigationTitle("Console Files")
        .task { await model.reload() }
        .fileImporter(isPresented: $isPicking, allowedContentTypes: kind == .systemSoftware ? [.folder] : [.item]) { result in
            guard case .success(let url) = result else { return }
            Task { await read(url) }
        }
        .confirmationDialog(kind == .keys ? "Remove the console keys from this device?" : "Remove the system data from this device?", isPresented: $isRemoving, titleVisibility: .visible) {
            AsyncButton("Remove", role: .destructive) {
                switch kind {
                case .keys: await model.removeKeys()
                case .systemSoftware: await model.removeSystemData()
                }
            }
        }
        .failureAlert($model.failure)
    }

    private func pick(_ kind: Kind) {
        self.kind = kind
        isPicking = true
    }

    private func remove(_ kind: Kind) {
        self.kind = kind
        isRemoving = true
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
