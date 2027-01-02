import PotooAppModel
import PotooInterface
import SwiftUI
import BurrowCore

struct AddFriendView: View {
    @State private var model: FriendsModel
    @Environment(\.dismiss) private var dismiss
    @State private var code: String
    @State private var finder: CodeFinder<Introduction>
    @State private var isScanning = false
    @State private var looksUpAtOnce: Bool

    init(model: FriendsModel, code: FriendCode?) {
        _model = State(initialValue: model)
        _finder = State(initialValue: model.codeFinder())
        _code = State(initialValue: code?.description ?? "")
        _looksUpAtOnce = State(initialValue: code != nil)
    }

    var body: some View {
        NavigationStack {
            SettingsForm {
                Section("Friend Code") {
                    CodeReaderRows(accepts: Self.accepts, scan: { isScanning = true }, found: read)
                    HStack {
                        TextField("Friend Code", text: $code, prompt: Text(verbatim: "XXXX-XXXX-XXXX-XXXX"))
                            .labelsHidden()
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.characters)
                            #endif
                            .onSubmit(lookUp)
                            .disabledWhileBusy()
                            .controllerField()
                        Button("Find", action: lookUp)
                            .secondaryButton()
                            .controllerFocus(action: lookUp)
                            .disabled(code.isEmpty || finder.isLooking)
                    }
                    if finder.isLooking {
                        LabeledContent("Looking for whoever has this code…") { ProgressView() }
                    }
                }
                if let found = finder.found {
                    Section {
                        FoundPerson(profile: found.profile)
                    }
                    Section {
                        AsyncButton("Send Friend Request") {
                            if await model.sendRequest(to: found) { dismiss() }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .frame(maxWidth: .infinity)
                        .defaultButton()
                        .controllerFocus(isDefault: true, shape: .capsule)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    } footer: {
                        Text("They become your friend once they accept.")
                            .frame(maxWidth: .infinity)
                            .multilineTextAlignment(.center)
                    }
                }
                Section {
                    FriendCodeRows(title: "Your Friend Code", friends: model.burrow.friends)
                }
            }
            .busyScope()
            .navigationTitle("Add Friend")
            .failureAlert(model.failure) { model.failure = nil }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .controllerFocus(isInBar: true) { dismiss() }
                }
            }
            .codeScanner(isPresented: $isScanning, prompt: "Point the camera at your friend’s code.", accepts: Self.accepts, found: read)
            .task {
                guard looksUpAtOnce else { return }
                looksUpAtOnce = false
                lookUp()
            }
        }
    }

    private static func accepts(_ text: String) -> Bool {
        FriendCode(shared: text) != nil
    }

    private func read(_ text: String) {
        code = FriendCode(shared: text)?.description ?? text
        lookUp()
    }

    private func lookUp() {
        Task { await finder.find(code) }
    }
}

private struct FoundPerson: View {
    let profile: Profile

    var body: some View {
        VStack(spacing: 10) {
            PlayerAvatarView(avatar: avatar, size: 72)
            Text(profile.name)
                .font(.title2.bold())
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    private var avatar: PlayerAvatar {
        PlayerAvatar(of: profile) ?? PlayerAvatar(animal: "", color: "")
    }
}
