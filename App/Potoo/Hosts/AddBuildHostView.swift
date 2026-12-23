import BurrowCore
import PotooAppModel
import SwiftUI

/// Adds a build host the way a friend is added: its friend code, typed or scanned. The host's owner
/// has to allow the request, so once it is sent the page goes back to the list, where the request waits.
struct AddBuildHostView: View {
    let model: BuildHostsModel
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var found: BuildHostsModel.Found?
    #if os(iOS)
    @State private var isScanning = false
    #endif

    var body: some View {
        SettingsForm {
            lookUp
            if let found {
                if found.standing == .notAHost {
                    Section {
                        Label("\(found.name) isn’t a build host.", systemImage: "exclamationmark.circle")
                    }
                } else {
                    ProfileTop(name: found.name) {
                        HostAvatarView(size: 96)
                    } details: {
                        switch found.standing {
                        case .asked: Text("Waiting for its owner to allow you")
                        case .added: Text("Already one of your build hosts")
                        case .new, .notAHost: EmptyView()
                        }
                    } actions: {}
                    Section {
                        if found.standing == .new {
                            AsyncButton("Send Request") {
                                if await model.send(found) != nil { dismiss() }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                            .frame(maxWidth: .infinity)
                            .defaultButton()
                            .controllerFocus(shape: .capsule)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                        }
                    } footer: {
                        if found.standing != .added {
                            Text("Its owner has to allow you. Once they do, it appears under Build Hosts and its games in Add Game.")
                                .frame(maxWidth: .infinity)
                                .multilineTextAlignment(.center)
                        }
                    }
                }
            }
        }
        .busyScope()
        .navigationTitle("Add Build Host")
        .onChange(of: code) { found = nil }
        .failureAlert(model.failure) { model.failure = nil }
        #if os(iOS)
        .navigationDestination(isPresented: $isScanning) {
            ScanCodeView(prompt: "Point the camera at the friend code on the build host’s Mac.", accepts: { FriendCode($0) != nil }) { payload in
                isScanning = false
                code = payload
                Task { await find() }
            }
            .controllerBack()
        }
        #endif
    }

    private var lookUp: some View {
        Section {
            #if os(iOS)
            if ScanCodeView.isSupported {
                Button("Scan Code", systemImage: "qrcode.viewfinder") { isScanning = true }
                    .controllerFocus { isScanning = true }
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
                    .controllerField()
                AsyncButton("Find", action: find)
                    .buttonStyle(.bordered)
                    .controllerFocus(shape: .capsule)
                    .disabled(code.isEmpty)
            }
        } header: {
            Text("Friend Code")
        } footer: {
            Text("Ask the person who runs the build host for its friend code. It’s shown on their Mac under Build Hosts.")
        }
    }

    private func find() async {
        found = await model.lookUp(code: code)
    }
}
