import PotooAppModel
import PotooConsole
import PotooMacHost
import PotooUpdates
import SwiftUI

@main
struct PotooHostApp: App {
    @State private var host = StandaloneHost { ConsoleSystemFiles(keysFile: $0, systemFolder: $0.deletingLastPathComponent()) }
    @State private var updates = UpdateOffer.running == .feed ? AppUpdates(isBusy: { false }, waits: { false }) : nil

    var body: some Scene {
        Window(Text(verbatim: Bundle.main.displayName), id: "host") {
            HostRoot(host: host)
        }
        .defaultSize(width: 620, height: 720)
        .commands { HostCommands(updates: updates) }
        Window("Jobs and Builds", id: BuildHostWindow.id) {
            BuildHostWindow(model: host.activity, whereToStart: "Start it in the main window.")
        }
        .keyboardShortcut("b", modifiers: [.command, .shift])
        .defaultSize(width: 720, height: 520)
        .defaultLaunchBehavior(.suppressed)
        Window("Licenses", id: LicensesView.id) {
            NavigationStack { LicensesView() }
        }
        .commandsRemoved()
        .defaultSize(width: 520, height: 620)
        .defaultLaunchBehavior(.suppressed)
        Settings {
            NavigationStack { HostSettings(host: host.model, updates: updates) }
                .frame(width: 520, height: 460)
        }
    }
}

private struct HostRoot: View {
    let host: StandaloneHost

    var body: some View {
        NavigationStack {
            ThisMacHostPage(model: host.model, console: host.console, quit: host.quit)
                .environment(\.formIntro, FormIntro(symbol: "hammer", title: "This Mac as a Build Host", text: "It makes games ready for your devices and the people you allow. Start it, add your game folders, then add its code in Potoo on each device."))
                .navigationTitle(Text(verbatim: Bundle.main.displayName))
        }
        .controllerFocusGroup()
        .choicePanelHost()
        .presentationWindow()
        .frame(minWidth: 480, minHeight: 420)
        .task { await host.follow() }
    }
}

private struct HostSettings: View {
    let host: ThisMacHostModel
    let updates: AppUpdates?

    var body: some View {
        SettingsForm {
            UpdatesSections(updates: updates)
            ThisMacEngineUpdates(model: host)
        }
        .navigationTitle("General")
        .task { await host.follow() }
    }
}

private struct HostCommands: Commands {
    let updates: AppUpdates?
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            if let updates {
                Button("Check for Updates…") { updates.check() }
                    .disabled(!updates.canCheck)
            }
            Button("Licenses") { openWindow(id: LicensesView.id) }
        }
    }
}

extension View {
    func pageBar() -> some View {
        self
    }
}
