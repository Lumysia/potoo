import PotooAppModel
import PotooInterface
import SwiftUI
#if os(iOS)
import PotooSystem
#endif

@main
struct PotooApp: App {
    @State private var launch = Launch.shared
    @Environment(\.scenePhase) private var scenePhase
    #if os(macOS)
    @NSApplicationDelegateAdaptor private var quitting: QuitDelegate
    #else
    @UIApplicationDelegateAdaptor private var pushDelegate: PushDelegate
    #endif

    init() {
        NoticeDelegate.shared.install()
        Launch.shared.begin()
    }

    var body: some Scene {
        WindowGroup(id: Self.mainWindow) {
            Group {
                switch launch.phase {
                case .starting:
                    ProgressView()
                case .ready(let players):
                    PlayersRoot(players: players)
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
                            await launch.tryAgain()
                        }
                        .defaultButton()
                    }
                }
            }
            #if os(macOS)
            .frame(minWidth: PresentationSize.mainWindowMinimum.width, minHeight: PresentationSize.mainWindowMinimum.height)
            #endif
            .onOpenURL { launch.open($0) }
        }
        #if os(macOS)
        .commands { AppCommands(players: players, updates: launch.updates) }
        .defaultSize(PresentationSize.mainWindow)
        #else
        .commands { AppCommands(players: players) }
        #endif
        #if os(macOS)
        Window("Build Host", id: BuildHostWindow.id) {
            if case .ready(let players) = launch.phase, let app = players.app, let model = app.buildHostActivity() {
                BuildHostWindow(model: model, whereToStart: "Start it in Me › Devices and Hosts › Build Hosts › This Mac as a Build Host.")
                    .appModels(app, players: players)
            }
        }
        .keyboardShortcut("b", modifiers: [.command, .shift])
        .defaultSize(width: 720, height: 520)
        Window("Shared Game", id: SharedGameWindow.id) {
            if case .ready(let players) = launch.phase, let app = players.app {
                SharedGameWindow(app: app)
                    .appModels(app, players: players)
            }
        }
        .commandsRemoved()
        .restorationBehavior(.disabled)
        .defaultSize(width: 1120, height: 630)
        MenuBarExtra(isInserted: Binding(get: { players?.app?.calls?.call != nil }, set: { _ in })) {
            if let app = players?.app, let calls = app.calls, let call = calls.call {
                Section(app.callTitle(call.place)) {
                    Toggle("Mute Microphone", isOn: Binding(get: { calls.isMuted }, set: { isMuted in Task { await calls.setMuted(isMuted) } }))
                    Button("Hang Up") { Task { await calls.leave() } }
                }
            }
        } label: {
            Label("Voice call", systemImage: players?.app?.calls?.isMuted == false ? "mic.fill" : "mic.slash.fill")
        }
        Window("Licenses", id: LicensesView.id) {
            NavigationStack { LicensesView() }
        }
        .commandsRemoved()
        .defaultSize(width: 520, height: 620)
        Settings {
            switch launch.phase {
            case .starting:
                MacSettingsStarting(failure: nil)
            case .ready(let players):
                MacSettings(players: players, updates: launch.updates)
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

    private var players: PlayersModel? { launch.players }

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
}

struct PlayersRoot: View {
    let players: PlayersModel

    var body: some View {
        page.setupGuide(players)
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

extension DeviceClass {
    static var current: DeviceClass {
        #if os(macOS)
        .mac
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? .iPad : .iPhone
        #endif
    }
}
