import PotooAppModel
import PotooInterface
import SwiftUI

extension AppModel {
    /// Opens a game's settings: one sheet over the window on a Mac, the next page of the stack on
    /// an iPhone or iPad.
    func showGameSettings(_ title: TitleID, pane: GameSettingsRequest.Pane = .settings) {
        #if os(macOS)
        gameSettings = GameSettingsRequest(title: title, pane: pane)
        #else
        push(pane == .storage ? .installOptions(title) : .gameSettings(title))
        #endif
    }
}

#if os(macOS)
/// Everything about a game that is set and not played, on a Mac: one sheet with a tab for each
/// part, where an iPhone pushes page after page. The window behind keeps the game's page.
struct GameSettingsSheet: View {
    private let title: TitleID
    private let app: AppModel
    @State private var pane: GameSettingsRequest.Pane
    @State private var settings: SettingsModel
    @Environment(\.dismiss) private var dismiss

    init(request: GameSettingsRequest, app: AppModel) {
        title = request.title
        self.app = app
        _pane = State(initialValue: request.pane)
        _settings = State(initialValue: app.settings(for: request.title))
    }

    var body: some View {
        TabView(selection: $pane) {
            Tab("Settings", systemImage: "gearshape", value: .settings) {
                page { SettingsView(model: settings, showsTools: false) }
            }
            Tab("Version and Storage", systemImage: "internaldrive", value: .storage) {
                page { InstallOptionsView(model: app.installOptions(of: title)) }
            }
            if let mods = settings.mods {
                Tab("Mods", systemImage: "puzzlepiece.extension", value: .mods) {
                    page { ModsView(model: mods) }
                }
            }
            if let cheats = settings.cheats {
                Tab("Cheats", systemImage: "wand.and.stars", value: .cheats) {
                    page { CheatsView(model: cheats) }
                }
            }
            if let search = settings.valueSearch {
                Tab("Find a Value", systemImage: "magnifyingglass", value: .valueSearch) {
                    page { ValueSearchView(model: search) }
                }
            }
            if let amiibo = settings.amiibo {
                Tab("amiibo", systemImage: "dot.radiowaves.left.and.right", value: .amiibo) {
                    page { AmiiboView(model: amiibo) }
                }
            }
        }
        .frame(width: 640, height: 520)
        .task { await settings.followSession() }
    }

    private func page(@ViewBuilder _ content: () -> some View) -> some View {
        NavigationStack {
            content()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}
#endif
