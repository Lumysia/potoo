import BurrowCore
import PotooAppModel
import SwiftUI

struct AddBuildHostView: View {
    let model: BuildHostsModel
    @Environment(\.dismiss) private var dismiss
    @State private var code: String
    @State private var finder: CodeFinder<BuildHostsModel.Found>
    @State private var isScanning = false
    @State private var looksUpAtOnce: Bool

    init(model: BuildHostsModel, code: FriendCode? = nil) {
        self.model = model
        _finder = State(initialValue: model.codeFinder())
        _code = State(initialValue: code?.description ?? "")
        _looksUpAtOnce = State(initialValue: code != nil)
    }

    var body: some View {
        SettingsForm {
            lookUp
            if let found = finder.found {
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
        .failureAlert(model.failure) { model.failure = nil }
        .codeScanner(isPresented: $isScanning, prompt: "Point the camera at the friend code on the build host’s Mac.", accepts: Self.accepts, found: read)
        .task {
            guard looksUpAtOnce else { return }
            looksUpAtOnce = false
            find()
        }
    }

    private var lookUp: some View {
        Section {
            CodeReaderRows(accepts: Self.accepts, scan: { isScanning = true }, found: read)
            HStack {
                TextField("Friend Code", text: $code, prompt: Text(verbatim: "XXXX-XXXX-XXXX-XXXX"))
                    .labelsHidden()
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.characters)
                    #endif
                    .onSubmit(find)
                    .disabledWhileBusy()
                    .controllerField()
                Button("Find", action: find)
                    .secondaryButton()
                    .controllerFocus(shape: .capsule, action: find)
                    .disabled(code.isEmpty || finder.isLooking)
            }
            if finder.isLooking {
                LabeledContent("Looking for whoever has this code…") { ProgressView() }
            }
        } header: {
            Text("Friend Code")
        } footer: {
            Text("Ask the person who runs the build host for its friend code. It’s shown on their Mac under Build Hosts.")
        }
    }

    private static func accepts(_ text: String) -> Bool {
        FriendCode(shared: text) != nil
    }

    private func read(_ text: String) {
        code = FriendCode(shared: text)?.description ?? text
        find()
    }

    private func find() {
        Task { await finder.find(code) }
    }
}

struct AddBuildHostSheet: View {
    let model: BuildHostsModel
    let code: FriendCode?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            AddBuildHostView(model: model, code: code)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                            .controllerFocus(isInBar: true) { dismiss() }
                    }
                }
        }
    }
}
