import PotooAppModel
import PotooInterface
import SwiftUI
import BurrowCore

extension View {
    /// Shows a person's page over this view while `person` is set, growing out of `picture` when
    /// a tap on one opened it; `closed` runs once the page has gone.
    func friendProfile(_ person: Binding<PotooInterface.PersonID?>, from picture: Binding<Namespace.ID?> = .constant(nil), closed: @escaping () -> Void = {}) -> some View {
        sheet(item: Binding(get: { person.wrappedValue.map(ShownProfile.init) }, set: { person.wrappedValue = $0?.id })) {
            picture.wrappedValue = nil
            closed()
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
/// page belongs to the app's window, which lies under the game. A controller's focus rings it
/// in `ring`.
struct ProfileButton<Label: View>: View {
    let person: PotooInterface.PersonID
    var ring = FocusRingShape.circle
    @ViewBuilder let label: Label
    @Environment(AppModel.self) private var app
    @Environment(\.profileOrigin) private var shownFrom
    @Environment(\.isOnGlass) private var isInGameMenu
    @Namespace private var picture

    var body: some View {
        if isInGameMenu {
            label
        } else {
            Button(action: open) {
                label.environment(\.pictureOrigin, picture)
            }
            .controllerFocus(shape: ring, action: open)
        }
    }

    private func open() {
        shownFrom?.wrappedValue = picture
        app.open(.friend(person))
    }
}

private struct FriendProfileSheet: View {
    let person: PotooInterface.PersonID
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            FriendProfilePage(person: person)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                            .defaultButton { dismiss() }
                            .controllerFocus(isInBar: true) { dismiss() }
                    }
                }
        }
    }
}

/// A person's page, for a sheet of its own or pushed onto another page's stack.
struct FriendProfilePage: View {
    let person: PotooInterface.PersonID
    @Environment(AppModel.self) private var app

    var body: some View {
        if let burrow = app.identity.burrow {
            FriendProfileView(model: app.profile(of: person, on: burrow))
        }
    }
}

private struct FriendProfileView: View {
    @State var model: FriendProfileModel
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var isConfirmingRemoval = false
    @State private var isConfirmingBlock = false

    var body: some View {
        SettingsForm {
            if let person = model.person {
                ProfileTop(name: person.displayName) {
                    PersonAvatarView(person: person, size: 96, showsPresence: true)
                } details: {
                    if let name = model.profileName { Text(verbatim: name) }
                    status(of: person)
                } actions: {
                    if model.isFriend { Actions(person: person, model: model) }
                }
                if model.identityNeedsAttention {
                    Section {
                        Label {
                            Text("This person’s identity changed. Compare the safety code with them before you trust it.")
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(Theme.warning)
                        }
                    }
                }
                if model.isFriend {
                    Section {
                        PersonActivityLink(person: person.id, model: app.moments(on: model.burrow))
                    }
                    Section {
                        NameField(title: "Nickname", placeholder: person.profile.name, stored: person.nickname ?? "") { name in
                            await model.setNickname(name)
                            return true
                        }
                    } footer: {
                        Text("Only you see a nickname.")
                    }
                    Section {
                        PageLink("Safety Code") { SafetyCodeView(model: model) }
                        AsyncButton(model.isFavorite ? "Remove from Favorites" : "Add to Favorites") {
                            await model.setFavorite(!model.isFavorite)
                        }
                        .controllerFocus()
                        .formRowButtons()
                    }
                }
                Section {
                    if model.isFriend {
                        Button("Remove Friend", role: .destructive) { isConfirmingRemoval = true }
                            .controllerFocus { isConfirmingRemoval = true }
                    }
                    if model.isBlocked {
                        AsyncButton("Unblock") { await model.setBlocked(false) }
                            .controllerFocus()
                    } else {
                        Button("Block", role: .destructive) { isConfirmingBlock = true }
                            .controllerFocus { isConfirmingBlock = true }
                    }
                }
                .formRowButtons()
            } else {
                ContentUnavailableView("Person Not Found", systemImage: "person.slash")
            }
        }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await model.follow() }
        .failureAlert(model.failure) { model.failure = nil }
        .question(isPresented: $isConfirmingRemoval) { removal }
        .question(isPresented: $isConfirmingBlock) { blocking }
    }

    private var name: String { model.person?.displayName ?? "" }

    private var removal: ChoiceList {
        ChoiceList(id: "remove-friend", title: Text("Remove \(name)?"), message: Text("You stop seeing each other’s status and rooms. You can add them again later."), choices: [
            Choice(id: "remove", title: Text("Remove Friend"), role: .destructive) {
                Task { if await model.remove() { dismiss() } }
            },
        ], startsOnCancel: true)
    }

    private var blocking: ChoiceList {
        ChoiceList(id: "block", title: Text("Block \(name)?"), message: Text("They stop being your friend and can’t send you messages or friend requests."), choices: [
            Choice(id: "block", title: Text("Block"), role: .destructive) { Task { await model.setBlocked(true) } },
        ], startsOnCancel: true)
    }

    @ViewBuilder
    private func status(of person: Person) -> some View {
        if model.isBlocked {
            Text("Blocked")
        } else if let game = model.playing?.gameName {
            Label("Playing \(game)", systemImage: "gamecontroller.fill")
                .foregroundStyle(Theme.playing)
        } else if model.isFriend {
            PresenceText(presence: person.presence)
        }
    }
}

/// What the player can do with a friend, as a contact card offers it: Message; Join while the
/// friend hosts a room with a free seat, Invite while the player hosts one, otherwise Play, the
/// games to open a room for them in; and Mute.
private struct Actions: View {
    let person: Person
    let model: FriendProfileModel
    @Environment(AppModel.self) private var app
    @State private var games: [Game] = []

    var body: some View {
        ProfileAction(title: "Message", systemImage: "message.fill") {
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
        } else if !model.canJoin {
            ProfileMenu(title: "Play Together", systemImage: "gamecontroller.fill", list: PlayTogetherGames.choices(games, inviting: .person(model.id), app: app))
            .findsGamesToPlayTogether($games)
        }
        MuteAction(isMuted: person.isMuted) { await model.setMuted($0) }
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
                        .controllerFocus()
                        .formRowButtons()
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
