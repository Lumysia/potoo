import BurrowCore
import PotooAppModel
import SwiftUI

/// Adds a build host the way a friend is added: its friend code, typed or scanned. The host's owner
/// has to allow the request, so the page says it waits and the host shows up once they do.
struct AddBuildHostView: View {
    let model: BuildHostsModel
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var found: BuildHostsModel.Found?
    @State private var isSent = false
    #if os(iOS)
    @State private var isScanning = false
    #endif

    var body: some View {
        SettingsForm {
            if isSent, let found {
                sent(found)
            } else {
                lookUp
                if let found {
                    Section {
                        FoundHost(name: found.name)
                    }
                    answer(found)
                }
            }
        }
        .busyScope()
        .navigationTitle("Add Build Host")
        .onChange(of: code) { found = nil }
        #if os(iOS)
        .navigationDestination(isPresented: $isScanning) {
            ScanCodeView(prompt: "Point the camera at the friend code on the build host’s Mac.", accepts: { FriendCode($0) != nil }) { payload in
                isScanning = false
                code = payload
                Task { await find() }
            }
        }
        #endif
    }

    private var lookUp: some View {
        Section {
            #if os(iOS)
            if ScanCodeView.isSupported {
                Button("Scan Code", systemImage: "qrcode.viewfinder") { isScanning = true }
            }
            #endif
            HStack {
                TextField("Friend Code", text: $code, prompt: Text(verbatim: "XXXX-XXXX-XXXX-XXXX"))
                    .labelsHidden()
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.characters)
                    #endif
                    .onSubmit { Task { await find() } }
                    .disabledWhileBusy()
                AsyncButton("Find", action: find)
                    .buttonStyle(.bordered)
                    .disabled(code.isEmpty)
            }
        } header: {
            Text("Friend Code")
        } footer: {
            Text("Ask the person who runs the build host for its friend code. It’s shown on their Mac under Build Hosts.")
        }
    }

    @ViewBuilder
    private func answer(_ found: BuildHostsModel.Found) -> some View {
        switch found.standing {
        case .new:
            Section {
                AsyncButton("Send Request") {
                    if await model.send(found) { isSent = true }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .frame(maxWidth: .infinity)
                .keyboardShortcut(.defaultAction)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            } footer: {
                Text("Its owner has to allow you. Once they do, its games appear in Add Game.")
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
            }
        case .asked:
            Section {
                Label("You already asked \(found.name). It shows up here once its owner allows you.", systemImage: "clock")
            }
        case .added:
            Section {
                Label("\(found.name) is already one of your build hosts.", systemImage: "checkmark.circle.fill")
            }
        case .notAHost:
            Section {
                Label("\(found.name) isn’t a build host.", systemImage: "exclamationmark.circle")
            }
        }
    }

    @ViewBuilder
    private func sent(_ found: BuildHostsModel.Found) -> some View {
        Section {
            VStack(spacing: 12) {
                Image(systemName: "paperplane.circle.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(.secondary)
                Text("Request Sent to \(found.name)")
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                Text("Its owner has to allow you. It appears under Build Hosts once they do.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .accessibilityElement(children: .combine)
        }
        Section {
            Button("Done") { dismiss() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .frame(maxWidth: .infinity)
                .keyboardShortcut(.defaultAction)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
        }
    }

    private func find() async {
        found = await model.lookUp(code: code)
    }
}

private struct FoundHost: View {
    let name: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "desktopcomputer")
                .font(.system(size: 56))
                .foregroundStyle(.secondary)
            Text(verbatim: name)
                .font(.title2.bold())
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}
