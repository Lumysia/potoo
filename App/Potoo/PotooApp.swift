import PotooAppModel
import PotooAssembly
import PotooInterface
import SwiftUI
#if os(macOS)
import PotooUpdates
#else
import PotooSystem
#endif

@main
struct PotooApp: App {
    @State private var startup = Startup.starting
    @State private var waitingLinks: [URL] = []
    @Environment(\.scenePhase) private var scenePhase
    #if os(macOS)
    @State private var updates: AppUpdates?
    @NSApplicationDelegateAdaptor private var quitting: QuitDelegate
    #else
    @UIApplicationDelegateAdaptor private var pushDelegate: PushDelegate
    #endif

    init() {
        NoticeDelegate.shared.install()
    }

    var body: some Scene {
        WindowGroup(id: Self.mainWindow) {
            Group {
                switch startup {
                case .starting:
                    ProgressView()
                case .ready(let players):
                    PlayersRoot(players: players)
                        .task { await players.follow() }
                        .onChange(of: players.app.map(ObjectIdentifier.init), initial: true) {
                            if scenePhase == .active, let app = players.app { handOver(app, as: .active) }
                            #if os(macOS)
                            quitting.app = players.app
                            #endif
                        }
                        .onChange(of: scenePhase) { _, phase in
                            if let app = players.app { handOver(app, as: phase) }
                            if phase == .active, let app = players.app {
                                Task {
                                    await app.identity.burrow?.catchUp()
                                    await app.notices.settleBadge()
                                }
                            }
                            if phase == .active, let app = players.app { Task { await app.saveImport.pickUp() } }
                            if phase == .active, let app = players.app { Task { await app.services.workshop.look() } }
                            #if os(iOS)
                            if phase == .active { PushRegistration.shared.refresh() }
                            #endif
                        }
                case .failed(let reason):
                    StartFailure(reason: reason) {
                        AsyncButton("Try Again") {
                            startup = .starting
                            await start()
                        }
                        .defaultButton()
                    }
                }
            }
            #if os(macOS)
            .frame(minWidth: PresentationSize.mainWindowMinimum.width, minHeight: PresentationSize.mainWindowMinimum.height)
            #endif
            .task { await start() }
            .onOpenURL { url in
                if case .ready(let players) = startup { players.open(url) } else { waitingLinks.append(url) }
            }
        }
        #if os(macOS)
        .commands { AppCommands(players: players, updates: updates) }
        .defaultSize(PresentationSize.mainWindow)
        #else
        .commands { AppCommands(players: players) }
        #endif
        #if os(macOS)
        Window("Build Host", id: BuildHostWindow.id) {
            if case .ready(let players) = startup, let app = players.app, let model = app.buildHostActivity() {
                BuildHostWindow(model: model, whereToStart: "Start it in Me › Devices and Hosts › Build Hosts › This Mac as a Build Host.")
                    .appModels(app, players: players)
            }
        }
        .keyboardShortcut("b", modifiers: [.command, .shift])
        .defaultSize(width: 720, height: 520)
        Window("Licenses", id: LicensesView.id) {
            NavigationStack { LicensesView() }
        }
        .commandsRemoved()
        .defaultSize(width: 520, height: 620)
        Settings {
            switch startup {
            case .starting:
                MacSettingsStarting(failure: nil)
            case .ready(let players):
                MacSettings(players: players, updates: updates)
            case .failed(let reason):
                MacSettingsStarting(failure: reason)
            }
        }
        .windowResizability(.contentSize)
        #endif
    }

    /// Without a name the system keeps the window's size under the name of its content type, which
    /// is new in every build.
    private static let mainWindow = "main"

    private var players: PlayersModel? {
        if case .ready(let players) = startup { players } else { nil }
    }

    private func handOver(_ app: AppModel, as phase: ScenePhase) {
        switch phase {
        case .active:
            Task { await app.handingOver.comeBack() }
        #if os(iOS)
        case .background:
            let time = BackgroundTime("hand over what was sent")
            Task {
                await app.handingOver.leave()
                time.end()
            }
        #endif
        default:
            break
        }
    }

    private func start() async {
        guard case .starting = startup else { return }
        #if os(macOS)
        if updates == nil { updates = .ofPotoo { players } }
        #endif
        do throws(Reason) {
            let players = PlayersModel(stacks: try Assembly.live(root: Assembly.defaultRoot, deviceClass: .current, engines: Flavour.engines, hasICloud: Flavour.hasICloud, firstPlayerName: String(localized: "Player 1"), pictures: PlayerPictureRenderer()))
            startup = .ready(players)
            waitingLinks.forEach(players.open)
            waitingLinks = []
            WorkKeeper.shared.follow(players)
            await players.start(resuming: LaunchOptions().route)
        } catch {
            Log("startup").problem("phase=open reason=\(error)")
            startup = .failed(error)
        }
    }
}

struct PlayersRoot: View {
    let players: PlayersModel

    var body: some View {
        page
            .setupGuide(players)
            .task(id: players.app.map(ObjectIdentifier.init)) {
                guard let app = players.app else { return }
                NoticeDelegate.shared.serve(app)
                await app.run()
            }
    }

    @ViewBuilder
    private var page: some View {
        switch players.phase {
        case .opening:
            OpeningView()
        case .choosing:
            PlayerChooser(players: players)
                .environment(players.pictures)
                .playerSwitching(players)
        case .ready(let app):
            RootView(model: app)
                .id(ObjectIdentifier(app))
                .saveImports(app.saveImport)
                .appModels(app, players: players)
                .playerSwitching(players, isInFront: app.presented != .me)
        case .movingGames(let moving):
            GamesMovingView(moving: moving)
        case .removingData:
            ProgressView("Removing Potoo Data…")
        case .failed(let reason):
            StartFailure(reason: reason) {
                AsyncButton("Try Again") { await players.openAgain() }
                    .defaultButton()
                if players.players.count > 1 {
                    Button("Choose Another Player") { players.chooseAfterFailure() }
                }
            }
        }
    }
}

private struct OpeningView: View {
    static let patience: Duration = .seconds(15)
    @State private var slow = false

    var body: some View {
        VStack(spacing: 16) {
            ProgressView()
            if slow {
                Text("Potoo is taking longer than usual to open. It keeps trying; you can leave it open.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
            }
        }
        .task {
            try? await Task.sleep(for: Self.patience)
            slow = true
        }
    }
}

struct StartFailure<Actions: View>: View {
    let reason: Reason
    @ViewBuilder let actions: Actions

    var body: some View {
        ContentUnavailableView {
            Label("Potoo Couldn’t Start", systemImage: "exclamationmark.triangle")
        } description: {
            Text(reason.message)
        } actions: {
            actions
        }
    }
}

extension StartFailure where Actions == EmptyView {
    init(reason: Reason) {
        self.init(reason: reason) {}
    }
}

private enum Startup {
    case starting
    case ready(PlayersModel)
    case failed(Reason)
}

private struct LaunchOptions {
    var route: AppRoute?

    init(defaults: UserDefaults = .standard) {
        if let link = defaults.string(forKey: "PotooRoute"), let url = URL(string: link) {
            route = try? AppRoute(url: url)
        }
    }
}

extension DeviceClass {
    static var current: DeviceClass {
        #if os(macOS)
        .mac
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? .iPad : .iPhone
        #endif
    }
}
