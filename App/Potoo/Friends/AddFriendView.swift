import PotooAppModel
import PotooInterface
import SwiftUI
import BurrowCore

struct AddFriendView: View {
    @State private var model: FriendsModel
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var found: Introduction?
    @State private var invite: Invite?

    init(model: FriendsModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        NavigationStack {
            SettingsForm {
                Section("Friend Code") {
                    HStack {
                        TextField("Friend Code", text: $code, prompt: Text(verbatim: "XXXX-XXXX-XXXX-XXXX"))
                            .labelsHidden()
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.characters)
                            #endif
                            .onSubmit { Task { await lookUp() } }
                            .disabledWhileBusy()
                            .controllerField()
                        AsyncButton("Find", action: lookUp)
                            .buttonStyle(.bordered)
                            .disabled(code.isEmpty)
                            .controllerFocus()
                    }
                }
                if let found {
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
                    FriendCodeRow(title: "Your Friend Code", friends: model.burrow.friends)
                    if let invite {
                        ShareLink(item: invite.link) {
                            Label("Share Invite Link", systemImage: "square.and.arrow.up")
                        }
                        .copyable(invite.link.absoluteString)
                    }
                } footer: {
                    if let invite {
                        Text("The link works until \(invite.expires, format: .dateTime.month().day()).")
                    }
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
            .task {
                if let current = await model.burrow.friends.invites().first(where: { $0.expires > .now }) {
                    invite = current
                } else {
                    invite = try? await model.burrow.friends.makeInvite(uses: nil, validFor: .seconds(7 * 24 * 3600))
                }
            }
        }
    }

    private func lookUp() async {
        found = await model.lookUp(code: code)
    }
}

/// The person a friend code found, shown as themselves: their picture and name.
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
