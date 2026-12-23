import PotooAppModel
import PotooInterface
import SwiftUI

extension AppModel {
    /// Opens a game's settings: one sheet over the window on a Mac, the next page of the stack on
    /// an iPhone or iPad.
    func showGameSettings(_ title: TitleID, pane: GameSettingsRequest.Pane = .settings) {
        #if os(macOS)
        present(.gameSettings(GameSettingsRequest(title: title, pane: pane)))
        #else
        push(pane == .storage ? .installOptions(title) : .gameSettings(title))
        #endif
    }
}

#if os(macOS)
/// Everything about a game that is set and not played, on a Mac: one sheet with its parts in a
/// sidebar, where an iPhone pushes page after page. The window behind keeps the game's page.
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
        HStack(spacing: 0) {
            List(selection: Binding<GameSettingsRequest.Pane?>(get: { pane }, set: { if let chosen = $0 { pane = chosen } })) {
                ForEach(panes, id: \.self) { label(for: $0).tag($0) }
            }
            .listStyle(.sidebar)
            .frame(width: 220)
            Divider()
            NavigationStack {
                part
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { dismiss() }
                                .defaultButton { dismiss() }
                        }
                    }
            }
            .id(pane)
        }
        .frame(width: 820, height: 560)
        .controllerPanes($pane, in: panes)
        .onExitCommand { dismiss() }
        .task { await settings.followSession() }
    }

    private var panes: [GameSettingsRequest.Pane] {
        var panes: [GameSettingsRequest.Pane] = [.settings, .storage]
        if settings.saves != nil { panes.append(.saves) }
        if settings.mods != nil { panes.append(.mods) }
        if settings.cheats != nil { panes.append(.cheats) }
        if settings.valueSearch != nil { panes.append(.valueSearch) }
        if settings.amiibo != nil { panes.append(.amiibo) }
        return panes
    }

    private func label(for pane: GameSettingsRequest.Pane) -> Label<Text, Image> {
        switch pane {
        case .settings: Label("Settings", systemImage: "gearshape")
        case .storage: Label("Version and Storage", systemImage: "internaldrive")
        case .saves: Label("Saves", systemImage: "icloud")
        case .mods: Label("Mods", systemImage: "puzzlepiece.extension")
        case .cheats: Label("Cheats", systemImage: "wand.and.stars")
        case .valueSearch: Label("Find a Value", systemImage: "magnifyingglass")
        case .amiibo: Label("amiibo", systemImage: "dot.radiowaves.left.and.right")
        }
    }

    @ViewBuilder
    private var part: some View {
        switch pane {
        case .settings:
            SettingsView(model: settings, showsTools: false)
        case .storage:
            InstallOptionsView(model: app.installOptions(of: title))
        case .saves:
            if let saves = settings.saves { SavesView(model: saves) }
        case .mods:
            if let mods = settings.mods { ModsView(model: mods) }
        case .cheats:
            if let cheats = settings.cheats { CheatsView(model: cheats) }
        case .valueSearch:
            if let search = settings.valueSearch { ValueSearchView(model: search) }
        case .amiibo:
            if let amiibo = settings.amiibo { AmiiboView(model: amiibo) }
        }
    }
}
#endif
