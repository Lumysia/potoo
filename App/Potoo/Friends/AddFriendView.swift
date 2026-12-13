import PotooAppModel
import SwiftUI
import BurrowCore

struct AddFriendView: View {
    let model: FriendsModel
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var found: Introduction?
    @State private var invite: Invite?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Friend Code", text: $code, prompt: Text(verbatim: "XXXX-XXXX-XXXX-XXXX"))
                        .font(.body.monospaced())
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.characters)
                        #endif
                        .onSubmit(lookUp)
                    Button("Find", action: lookUp)
                        .disabled(code.isEmpty)
                } footer: {
                    Text("Type the 16-character code a friend gave you. Spaces, dashes and upper or lower case don’t matter.")
                }
                if let found {
                    Section {
                        LabeledContent("Name", value: found.profile.name)
                        Button("Send Friend Request") {
                            Task { if await model.sendRequest(to: found) { dismiss() } }
                        }
                    } footer: {
                        Text("They become your friend once they accept.")
                    }
                }
                Section {
                    LabeledContent("Your Friend Code") {
                        Text(verbatim: model.burrow.identity.me.friendCode.description)
                            .font(.body.monospaced())
                            .textSelection(.enabled)
                    }
                    if let invite {
                        ShareLink(item: invite.link) {
                            Label("Share Invite Link", systemImage: "square.and.arrow.up")
                        }
                    }
                } footer: {
                    if let invite {
                        Text("The link works until \(invite.expires, format: .dateTime.month().day()).")
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Add Friend")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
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

    private func lookUp() {
        Task { found = await model.lookUp(code: code) }
    }
}
