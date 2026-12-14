import PotooAppModel
import PotooInterface
import SwiftUI
import BurrowCore

extension View {
    /// Shows a person's page over this view while `person` is set.
    func friendProfile(_ person: Binding<PotooInterface.PersonID?>) -> some View {
        sheet(isPresented: Binding(get: { person.wrappedValue != nil }, set: { if !$0 { person.wrappedValue = nil } })) {
            if let id = person.wrappedValue {
                FriendProfileSheet(person: id).sheetSize()
            }
        }
    }
}

private struct FriendProfileSheet: View {
    let person: PotooInterface.PersonID
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            if let burrow = app.identity.burrow {
                FriendProfileView(model: app.profile(of: person, on: burrow))
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { dismiss() }
                        }
                    }
            }
        }
    }
}

private struct FriendProfileView: View {
    @State var model: FriendProfileModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var nickname = ""
    @State private var isConfirmingRemoval = false
    @State private var isConfirmingBlock = false

    var body: some View {
        SettingsForm {
            if let person = model.person {
                Section {
                    Header(person: person, model: model)
                    if model.isFriend { Actions(model: model) }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                if model.identityNeedsAttention {
                    Section {
                        Label("This person’s identity changed. Compare the safety code with them before you trust it.", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }
                if model.isFriend {
                    Section {
                        TextField("Nickname", text: $nickname, prompt: Text(verbatim: person.profile.name))
                            .submitLabel(.done)
                            .onSubmit { Task { await model.setNickname(nickname) } }
                    } footer: {
                        Text("Only you see a nickname.")
                    }
                    if !model.moments.isEmpty {
                        Section("Moments") {
                            ForEach(model.moments.prefix(3)) { moment in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: moment.text)
                                    Text(moment.postedAt, format: .relative(presentation: .named))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                    Section {
                        Toggle("Mute", isOn: Binding(get: { person.isMuted }, set: { muted in Task { await model.setMuted(muted) } }))
                        NavigationLink("Safety Code") { SafetyCodeView(model: model) }
                    } footer: {
                        Text("A muted friend’s messages arrive without notifications.")
                    }
                }
                Section {
                    if model.isFriend {
                        Button("Remove Friend", role: .destructive) { isConfirmingRemoval = true }
                    }
                    if model.isBlocked {
                        AsyncButton("Unblock") { await model.setBlocked(false) }
                    } else {
                        Button("Block", role: .destructive) { isConfirmingBlock = true }
                    }
                }
            } else {
                ContentUnavailableView("Person Not Found", systemImage: "person.slash")
            }
        }
        .navigationTitle(Text(verbatim: model.person?.displayName ?? ""))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await model.follow() }
        .onAppear { nickname = model.person?.nickname ?? "" }
        .onChange(of: model.person?.nickname) { _, new in nickname = new ?? "" }
        .failureAlert(model.failure) { model.failure = nil }
        .confirmationDialog("Remove \(model.person?.displayName ?? "")?", isPresented: $isConfirmingRemoval, titleVisibility: .visible) {
            AsyncButton("Remove Friend", role: .destructive) {
                if await model.remove() { dismiss() }
            }
        } message: {
            Text("You stop seeing each other’s status and rooms. You can add them again later.")
        }
        .confirmationDialog("Block \(model.person?.displayName ?? "")?", isPresented: $isConfirmingBlock, titleVisibility: .visible) {
            AsyncButton("Block", role: .destructive) { await model.setBlocked(true) }
        } message: {
            Text("They stop being your friend and can’t send you messages or friend requests.")
        }
    }
}

private struct Header: View {
    let person: Person
    let model: FriendProfileModel

    var body: some View {
        VStack(spacing: 6) {
            PersonAvatarView(person: person, size: 96, showsPresence: true)
            Text(verbatim: person.displayName)
                .font(.title2.bold())
            if let name = model.profileName {
                Text(verbatim: name)
                    .foregroundStyle(.secondary)
            }
            status
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var status: some View {
        if model.isBlocked {
            Text("Blocked")
        } else if let game = person.playingGame {
            Label("Playing \(game)", systemImage: "gamecontroller.fill")
                .foregroundStyle(.green)
        } else if model.isFriend {
            PresenceText(presence: person.presence)
        }
    }
}

private struct Actions: View {
    let model: FriendProfileModel
    @Environment(AppModel.self) private var app

    var body: some View {
        HStack(spacing: 12) {
            Button {
                app.open(.chat(model.id))
            } label: {
                Label("Message", systemImage: "message.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            if model.canJoin, let room = model.room {
                AsyncButton {
                    app.play.failure = await app.play.join(room.pass)
                } label: {
                    Label("Join", systemImage: "gamecontroller.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
        .controlSize(.large)
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }
}

private struct SafetyCodeView: View {
    let model: FriendProfileModel

    var body: some View {
        SettingsForm {
            Section {
                if let words = model.safetyWords {
                    Text(verbatim: words.joined(separator: " "))
                        .font(.title3.monospaced())
                        .frame(maxWidth: .infinity)
                        .copyable(words.joined(separator: " "))
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                }
            } footer: {
                Text("If this person sees the same words on their device, nobody stands between you.")
            }
            if model.identityNeedsAttention {
                Section {
                    AsyncButton("The Words Match") { await model.confirmIdentity() }
                }
            }
        }
        .navigationTitle("Safety Code")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await model.loadSafetyCode() }
    }
}
