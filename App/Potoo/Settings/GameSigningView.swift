import PotooAppModel
import PotooInterface
import SwiftUI
import UniformTypeIdentifiers

struct GameSigningView: View {
    @Bindable var model: GameSigningModel
    @State private var isPicking = false
    @State private var isRemoving = false
    @State private var unavailable: CertificateLink.Installer?

    var body: some View {
        SettingsForm {
            certificate
            if let locked = model.locked { LockedCertificate(file: locked, model: model) }
            add
            #if os(iOS)
            GameMemory(allowed: model.state.memory)
            #endif
            if let app = model.state.app, model.state.certificate != app {
                Section {
                    CertificateRows(certificate: app)
                } header: {
                    Text("Certificate Potoo Was Installed With")
                } footer: {
                    Text("This is the one to import, with its private key.")
                }
            }
        }
        .navigationTitle("Game Signing")
        .task { await model.reload() }
        .onAppear { model.isOnScreen = true }
        .onDisappear {
            model.isOnScreen = false
            model.forgetLocked()
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            Task { await model.receive(url) }
            return true
        }
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.pkcs12]) { result in
            guard case .success(let url) = result else { return }
            Task { await model.receive(url) }
        }
        .question(isPresented: $isRemoving) {
            ChoiceList(id: "remove-certificate", title: Text("Remove the certificate from this device?"), message: model.state.isRequired ? Text("Games on this device won’t start until you import one again.") : nil, choices: [
                Choice(id: "remove", title: Text("Remove"), role: .destructive) { Task { await model.removeCertificate() } },
            ], startsOnCancel: true)
        }
        .failureAlert($model.failure)
        .question($unavailable, style: .alert) { installer in
            ChoiceList(id: "unavailable", title: Text("\(installer.name) Didn’t Open"), message: Text("It isn’t on this device, or its version can’t share its certificate yet."), choices: [], startsOnCancel: true, cancelTitle: Text("OK"))
        }
    }

    private var certificate: some View {
        Section {
            if let certificate = model.state.certificate {
                CertificateRows(certificate: certificate)
                if let problem = model.state.problem {
                    Label { Text(problem.message) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.failure) }
                } else {
                    Label { Text("Matches this copy of Potoo") } icon: { Image(systemName: "checkmark.seal.fill").foregroundStyle(Theme.success) }
                }
            } else {
                LabeledContent("Certificate") { Text("No Certificate") }
                if let problem = model.state.problem {
                    Label { Text(problem.message) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.failure) }
                }
            }
        } footer: {
            if !model.state.isRequired {
                Text("Games start on this Mac without a certificate. With one, Potoo signs them as it is signed itself.")
            } else if model.state.certificate == nil {
                Text("iPhone and iPad run only signed games, so Potoo signs each one here with your certificate. Until you import it, games still download and stay, but don’t start.")
            } else {
                Text("Potoo signs each game with this certificate before it starts. When it changes, import the new one and your games are signed again by themselves.")
            }
        }
    }

    private var add: some View {
        Section {
            Button(model.state.certificate == nil ? "Import Certificate File…" : "Replace Certificate…") { isPicking = true }
                .controllerFocus { isPicking = true }
            #if os(iOS)
            if model.state.certificate == nil || model.state.problem != nil {
                ForEach(CertificateLink.Installer.allCases) { installer in
                    Button("Get It from \(installer.name)") { ask(installer) }
                        .controllerFocus { ask(installer) }
                }
            }
            #endif
            PageLink("Where to Get the File") { CertificateGuide() }
            if model.state.certificate != nil {
                Button("Remove Certificate", role: .destructive) { isRemoving = true }
                    .controllerFocus { isRemoving = true }
            }
        } footer: {
            #if os(macOS)
            Text("You can also drop the .p12 file here. The certificate stays in this Mac’s Keychain and is never sent anywhere.")
            #else
            Text("You can also open the .p12 file from Files or a share sheet with Potoo. The certificate stays in this device’s Keychain and is never sent anywhere.")
            #endif
        }
    }

    #if os(iOS)
    private func ask(_ installer: CertificateLink.Installer) {
        Task {
            if await !UIApplication.shared.open(installer.request) { unavailable = installer }
        }
    }
    #endif
}

#if os(iOS)
/// What this copy's signature lets big games have, which the tool that installed it decided.
private struct GameMemory: View {
    let allowed: Set<MemoryAllowance>

    var body: some View {
        Section {
            LabeledContent(String("Increased Memory Limit")) { value(.increasedLimit) }
            LabeledContent(String("Extended Virtual Addressing")) { value(.extendedAddressing) }
        } header: {
            Text("Memory for Big Games")
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                Text("A free Apple ID is enough for most games. The largest ones need Increased Memory Limit, and a few need a paid developer account.")
                if !allowed.contains(.increasedLimit) {
                    Text("This copy of Potoo was installed without Increased Memory Limit. AltStore 2.3 or later and iloader keep it when they install Potoo.")
                }
            }
        }
    }

    private func value(_ allowance: MemoryAllowance) -> Text {
        allowed.contains(allowance) ? Text("Allowed") : Text("Not Allowed")
    }
}
#endif

struct GameSigningSheet: View {
    let model: GameSigningModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            GameSigningView(model: model)
                .toolbarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                            .defaultButton { dismiss() }
                    }
                }
        }
    }
}

private struct CertificateRows: View {
    let certificate: SigningCertificate

    var body: some View {
        LabeledContent("Name", value: certificate.name)
        LabeledContent("Team", value: certificate.team)
        LabeledContent("Expires") { Text(certificate.expires, format: .dateTime.year().month().day()) }
    }
}

private struct LockedCertificate: View {
    let file: GameSigningModel.LockedFile
    let model: GameSigningModel
    @State private var password = ""
    @FocusState private var isTyping: Bool

    var body: some View {
        Section {
            SecureField("Password", text: $password)
                .focused($isTyping)
                .onSubmit { Task { await unlock() } }
            AsyncButton("Import", action: unlock)
                .controllerFocus()
            Button("Cancel", role: .cancel, action: model.forgetLocked)
                .controllerFocus(action: model.forgetLocked)
        } header: {
            Text(verbatim: file.name)
        } footer: {
            if file.refusedPassword {
                Text("That password doesn’t open this certificate file.")
                    .foregroundStyle(Theme.failure)
            } else {
                Text("Enter the password this file was exported with.")
            }
        }
        .onAppear { isTyping = true }
    }

    private func unlock() async {
        let entered = password
        password = ""
        await model.unlock(password: entered)
    }
}

private struct CertificateGuide: View {
    var body: some View {
        SettingsForm {
            Section("What You Need") {
                Text("The certificate Potoo was installed with, together with its private key: one .p12 file, protected with a password. Another certificate won’t work, even one of your own.")
            }
            Section {
                Text("On the Mac that installed Potoo, open Xcode › Settings › Accounts, choose your team and then Manage Certificates. Control-click your certificate, choose Export Certificate and set a password.")
                #if os(iOS)
                Text("Send the file here with AirDrop or iCloud Drive and save it in Files, then import it.")
                #endif
            } header: {
                Text(verbatim: "Xcode")
            }
            #if os(iOS)
            Section("SideStore and AltStore") {
                Text("Go back and choose Get It from SideStore or AltStore, then confirm there. AltStore first asks for a password; any will do. This needs at least SideStore 0.6.2 or AltStore 2.2.1.")
                Text("You can also choose Export Signing Certificate in their settings and import that file.")
                Text("If the store makes a new certificate later, Potoo tells you here, and you get it once more.")
            }
            Section {
                Text("Go back and choose Get It from Feather, or import the .p12 file you added to Feather yourself.")
            } header: {
                Text(verbatim: "Feather")
            }
            Section {
                Text("Sideloadly doesn’t offer the certificate it makes for you. Let it sign Potoo with a .p12 file of your own instead, then import the same file here.")
            } header: {
                Text(verbatim: "Sideloadly")
            }
            Section("App Store and TestFlight") {
                Text("There is no certificate to export for a copy installed this way, so it can’t run games on iPhone or iPad. Install Potoo in one of the ways above.")
            }
            #endif
        }
        .navigationTitle("Where to Get the File")
    }
}
