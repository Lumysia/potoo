import PotooAppModel
import PotooInterface
import SwiftUI
import BurrowCore

extension View {
    /// Shows a person's page over this view while `person` is set, growing out of `picture` when
    /// a tap on one opened it.
    func friendProfile(_ person: Binding<PotooInterface.PersonID?>, from picture: Binding<Namespace.ID?> = .constant(nil)) -> some View {
        sheet(item: Binding(get: { person.wrappedValue.map(ShownProfile.init) }, set: { person.wrappedValue = $0?.id })) {
            picture.wrappedValue = nil
        } content: { shown in
            FriendProfileSheet(person: shown.id)
                .sheetSize()
                .growsFrom(.picture, in: picture.wrappedValue)
        }
    }
}

private struct ShownProfile: Identifiable {
    let id: PotooInterface.PersonID
}

/// A button that opens a person's page. On iPhone and iPad the page grows out of the person's
/// picture in the label and returns into it. Inside the in-game menu it is only its label: the
/// page belongs to the app's window, which lies under the game.
struct ProfileButton<Label: View>: View {
    let person: PotooInterface.PersonID
    @ViewBuilder let label: Label
    @Environment(AppModel.self) private var app
    @Environment(\.profileOrigin) private var shownFrom
    @Environment(\.isOnGlass) private var isInGameMenu
    @Namespace private var picture

    var body: some View {
        if isInGameMenu {
            label
        } else {
            Button {
                shownFrom?.wrappedValue = picture
                app.open(.friend(person))
            } label: {
                label.environment(\.pictureOrigin, picture)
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
                    VStack(spacing: 18) {
                        Header(person: person, model: model)
                        if model.isFriend { Actions(model: model) }
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                if model.identityNeedsAttention {
                    Section {
                        Label("This person’s identity changed. Compare the safety code with them before you trust it.", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }
                if model.isFriend {
                    Section {
                        LabeledContent("Nickname") {
                            TextField("Nickname", text: $nickname, prompt: Text(verbatim: person.profile.name))
                                .labelsHidden()
                                .multilineTextAlignment(.trailing)
                                .submitLabel(.done)
                                .onSubmit { Task { await model.setNickname(nickname) } }
                        }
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
        .padding(.top, 12)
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

/// What the player can do with a friend, as a contact card offers it: a row of round glass
/// buttons, each named underneath. Message is always there, Join while the friend hosts a room
/// with a free seat, Invite while the player hosts one.
private struct Actions: View {
    let model: FriendProfileModel
    @Environment(AppModel.self) private var app

    var body: some View {
        GlassEffectContainer {
            HStack(alignment: .top, spacing: 28) {
                ProfileAction(title: "Message", systemImage: "message.fill", isProminent: true) {
                    app.open(.chat(model.id))
                }
                if model.canJoin, let room = model.room {
                    ProfileAction(title: "Join", systemImage: "gamecontroller.fill") {
                        app.play.failure = await app.play.join(room.pass)
                    }
                }
                if model.canInvite {
                    ProfileAction(title: model.isInvited ? "Invited" : "Invite", systemImage: model.isInvited ? "checkmark" : "person.badge.plus") {
                        app.play.failure = await model.invite()
                    }
                    .disabled(model.isInvited)
                }
            }
        }
        .padding(.bottom, 4)
    }
}

/// One round glass button of a person's page with its name underneath; the picture gives way to
/// a spinner while the action runs, so the circle keeps its size.
private struct ProfileAction: View {
    let title: LocalizedStringKey
    let systemImage: String
    var isProminent = false
    let action: () async -> Void
    @State private var isRunning = false

    private static let side: CGFloat = 30

    var body: some View {
        VStack(spacing: 6) {
            if isProminent {
                button.buttonStyle(.glassProminent)
            } else {
                button.buttonStyle(.glass)
            }
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .buttonBorderShape(.circle)
        .controlSize(.large)
    }

    private var button: some View {
        Button {
            guard !isRunning else { return }
            isRunning = true
            Task {
                await action()
                isRunning = false
            }
        } label: {
            Label(title, systemImage: systemImage)
                .labelStyle(.iconOnly)
                .font(.title3)
                .contentTransition(.symbolEffect(.replace))
                .opacity(isRunning ? 0 : 1)
                .frame(width: Self.side, height: Self.side)
                .overlay {
                    if isRunning { ProgressView().controlSize(.small) }
                }
        }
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
