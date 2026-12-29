import PotooAppModel
import PotooInterface
import SwiftUI

struct GuidePageView: View {
    let page: GuidePage
    let guide: GuideModel
    let players: PlayersModel

    var body: some View {
        content
            .environment(\.formIntro, page.intro)
            .guideBar(guide, on: page)
            #if os(iOS)
            .readingColumn()
            #endif
    }

    private var app: AppModel { guide.parts.app }

    @ViewBuilder
    private var content: some View {
        switch page {
        case .welcome:
            GuideWelcome(guide: guide)
        case .start:
            GuideStart(guide: guide)
        case .bringIdentity:
            IdentitySteps(model: app.identity) { ProgressView() }
                .identityAlerts(app.identity, closed: guide.bringingFailed)
        case .you:
            if let player = players.active { GuidePlayer(guide: guide, players: players, player: player) }
        case .identity:
            GuideIdentity(guide: guide, name: players.active?.name ?? "")
        case .recoveryPhrase:
            IdentitySteps(model: app.identity) { ProgressView() }
                .identityAlerts(app.identity)
        case .buildHost:
            if let hosts = guide.parts.hosts { GuideBuildHost(guide: guide, hosts: hosts) }
        case .storage:
            #if os(macOS)
            GamesLocationSettings(model: players.gamesLocation, players: players, isInGuide: true)
                .guideContinues(guide)
            #endif
        case .macNeeds:
            #if os(macOS)
            if let mac = guide.parts.hosts?.thisMac {
                GuideMacNeeds(model: mac, console: guide.parts.systemFiles).guideContinues(guide)
            }
            #endif
        case .consoleFiles:
            if let files = guide.parts.systemFiles {
                ConsoleFilesView(model: files).guideContinues(guide)
            }
        case .gameFolders:
            #if os(macOS)
            if let mac = guide.parts.hosts?.thisMac {
                SettingsForm { ThisMacFolders(model: mac) }
                    .thisMacFailures(mac)
                    .guideContinues(guide)
            }
            #endif
        case .gameSigning:
            if let signing = app.gameSigning {
                GameSigningView(model: signing).guideContinues(guide)
            }
        case .saves:
            if let sync = app.saveSync {
                SettingsForm { SaveSyncRows(model: sync) }.guideContinues(guide)
            }
        case .firstGame:
            GuideFirstGame(guide: guide, games: guide.parts.games)
        case .sharing:
            GuideSharing(model: app.settings(for: nil)).guideContinues(guide)
        case .notifications:
            NotificationsView(model: guide.parts.notifications).guideContinues(guide)
        case .accent:
            AppearanceView(model: app.appearance).guideContinues(guide)
        case .controller:
            #if os(iOS)
            GuideController(controllers: app.services.system.controllers).guideContinues(guide)
            #endif
        case .ready:
            GuideReady(guide: guide)
        }
    }
}

private struct GuideWelcome: View {
    let guide: GuideModel

    var body: some View {
        SettingsForm {
            Section {
                GuidePoint(symbol: "gamecontroller", title: "Your Games", text: "Your own games run natively on Mac, iPhone and iPad.")
                GuidePoint(symbol: "desktopcomputer", title: "Built on a Mac", text: "Your Mac, or a friend’s, builds each game for your devices.")
                GuidePoint(symbol: "person.2", title: "With Friends", text: "Chat and play together, without an account.")
            }
        }
        .guideButtons(
            GuideButton(title: "Get Started") { await guide.proceed() },
            GuideButton(title: guide.isReplay ? "Close" : "Set Up Later") { guide.finishLater() }
        )
    }
}

private struct GuidePoint: View {
    let symbol: String
    let title: LocalizedStringKey
    let text: LocalizedStringKey

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: symbol).foregroundStyle(.tint)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

private struct GuideStart: View {
    let guide: GuideModel

    var body: some View {
        SettingsForm {
            Section {
                Button("Use the Identity from Another Device", action: link)
                    .controllerFocus(action: link)
                Button("Recover with Recovery Phrase", action: recover)
                    .controllerFocus(action: recover)
            } header: {
                Text("Already Have One")
            } footer: {
                Text("Your name, friends, chats and build hosts come with it.")
            }
        }
        .guideButtons(GuideButton(title: "Set Up as New") { await guide.proceed() })
    }

    private func link() {
        guide.bringIdentity()
        Task { await guide.parts.app.identity.link(deviceName: DeviceName.current) }
    }

    private func recover() {
        guide.bringIdentity(recovering: true)
    }
}

private struct GuidePlayer: View {
    let guide: GuideModel
    let players: PlayersModel
    let player: Player
    @State private var name: String
    @State private var avatar: PlayerAvatar
    @State private var chosenPhotos: [PlayerPhoto] = []

    init(guide: GuideModel, players: PlayersModel, player: Player) {
        self.guide = guide
        self.players = players
        self.player = player
        _name = State(initialValue: Self.isUnnamed(player) ? "" : player.name)
        _avatar = State(initialValue: player.avatar)
    }

    var body: some View {
        SettingsForm {
            PlayerFields(players: players, name: $name, avatar: $avatar, chosenPhotos: $chosenPhotos, prompt: player.name)
        }
        .guideButtons(GuideButton(title: "Continue", isEnabled: name.isEmpty || Player.name(name) != nil) { await save() })
        .onDisappear {
            for photo in chosenPhotos { players.discardPhoto(photo) }
        }
    }

    private static func isUnnamed(_ player: Player) -> Bool {
        player.name == String(localized: "Player 1")
    }

    private func save() async {
        let name = Player.name(name) ?? player.name
        if (name, avatar) != (player.name, player.avatar) {
            guard await players.edit(player.id, name: name, avatar: avatar) else { return }
        }
        await guide.proceed()
    }
}

private struct GuideIdentity: View {
    let guide: GuideModel
    let name: String

    var body: some View {
        SettingsForm {
            Section {
                GuidePoint(symbol: "desktopcomputer", title: "Games", text: "Build hosts send games only to people they know.")
                GuidePoint(symbol: "person.2", title: "Friends", text: "Chat, play together and see what friends play.")
                GuidePoint(symbol: "lock", title: "No Account", text: "There’s no email address or password. The identity is made here and kept on your devices.")
            }
        }
        .identityAlerts(guide.parts.app.identity)
        .guideButtons(
            GuideButton(title: "Create Online Identity") { await guide.parts.app.identity.create(name: name, deviceName: DeviceName.current) },
            GuideButton(title: "Set Up Later") { await guide.proceed() }
        )
    }
}

private struct GuideFirstGame: View {
    let guide: GuideModel
    let games: AddGameModel

    var body: some View {
        SettingsForm {
            #if os(macOS)
            if guide.lacksEngine, let mac = guide.parts.hosts?.thisMac { ThisMacEngines(model: mac, console: guide.parts.systemFiles) }
            #endif
            GameShelves(model: games)
        }
        .failureAlert(Binding(get: { games.failure }, set: { games.failure = $0 }))
        .guideContinues(guide)
    }
}

private struct GuideSharing: View {
    @State var model: SettingsModel

    var body: some View {
        SettingsForm {
            Section {
                SettingRows(settings: [GameRecordSettings.shareScores], model: model)
            }
        }
        .task { await model.follow() }
        .failureAlert($model.failure)
    }
}

private struct GuideReady: View {
    let guide: GuideModel

    var body: some View {
        SettingsForm {
            if !guide.undone.isEmpty {
                Section("Still to Do") {
                    ForEach(guide.undone, id: \.self) { page in
                        Button { guide.open(page) } label: {
                            Label(page.name, systemImage: page.intro.symbol)
                        }
                        .controllerFocus { guide.open(page) }
                    }
                }
            }
        }
        .guideButtons(GuideButton(title: "Open Potoo") { await guide.proceed() })
    }
}

#if os(iOS)
private struct GuideController: View {
    let controllers: any GameControllers
    @State private var connected: [ControllerInfo] = []

    var body: some View {
        SettingsForm {
            Section {
                ForEach(connected, id: \.id) { controller in
                    LabeledContent(controller.name) { Text("Connected") }
                }
                if connected.isEmpty {
                    Text("No Controller Connected").foregroundStyle(.secondary)
                }
            } footer: {
                if connected.isEmpty {
                    Text("Put the controller in pairing mode, then choose it in Settings › Bluetooth.")
                } else if let chord = ControllerInput.shared.overlayChord {
                    Text("In a game, hold \(Image(systemName: chord.first.symbol)) and \(Image(systemName: chord.second.symbol)) together to open Potoo’s menu.")
                        .accessibilityLabel(Text("In a game, hold \(chord.first.name) and \(chord.second.name) together to open Potoo’s menu."))
                }
            }
        }
        .task {
            connected = await controllers.connected()
            for await now in controllers.changes() { connected = now }
        }
    }
}
#endif
