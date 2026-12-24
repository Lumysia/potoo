import PotooAppModel
import PotooInterface
import SwiftUI
import UniformTypeIdentifiers

struct GameSigningView: View {
    @State private var model: GameSigningModel
    @State private var isPicking = false
    @State private var isRemoving = false
    @State private var picked: URL?
    @State private var isAskingPassword = false
    @State private var password = ""

    init(model: GameSigningModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        SettingsForm {
            Section {
                if let certificate = model.state.certificate {
                    LabeledContent("Certificate", value: certificate.name)
                    LabeledContent("Team", value: certificate.team)
                    LabeledContent("Expires") { Text(certificate.expires, format: .dateTime.year().month().day()) }
                } else {
                    LabeledContent("Certificate") { Text("No Certificate") }
                }
                if let problem = model.state.problem {
                    Label { Text(problem.message) } icon: { Image(systemName: "exclamationmark.triangle") }
                }
                Button(model.state.certificate == nil ? "Import Certificate…" : "Replace Certificate…") { isPicking = true }
                if model.state.certificate != nil {
                    Button("Remove Certificate", role: .destructive) { isRemoving = true }
                        .controllerFocus { isRemoving = true }
                }
            } footer: {
                if model.state.isRequired {
                    Text("Potoo signs each game on this device before it can start. Choose the .p12 file of the development certificate this app was installed with. It stays in this device’s Keychain and is never sent anywhere.")
                } else {
                    Text("Games start on this Mac without a certificate. With one, Potoo signs them as it is signed itself. It stays in this Mac’s Keychain and is never sent anywhere.")
                }
            }
        }
        .navigationTitle("Game Signing")
        .task { await model.reload() }
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.pkcs12]) { result in
            guard case .success(let url) = result else { return }
            picked = url
            password = ""
            isAskingPassword = true
        }
        .alert("Certificate Password", isPresented: $isAskingPassword) {
            SecureField("Password", text: $password)
            Button("Import") { read() }
            Button("Cancel", role: .cancel) { password = "" }
        } message: {
            Text("Enter the password this file was exported with.")
        }
        .question(isPresented: $isRemoving) {
            ChoiceList(id: "remove-certificate", title: Text("Remove the certificate from this device?"), message: model.state.isRequired ? Text("Games on this device won’t start until you import one again.") : nil, choices: [
                Choice(id: "remove", title: Text("Remove"), role: .destructive) { Task { await model.removeCertificate() } },
            ], startsOnCancel: true)
        }
        .failureAlert($model.failure)
    }

    private func read() {
        guard let picked else { return }
        let entered = password
        password = ""
        Task {
            let opened = picked.startAccessingSecurityScopedResource()
            defer { if opened { picked.stopAccessingSecurityScopedResource() } }
            await model.importCertificate(from: picked, password: entered)
        }
    }
}
