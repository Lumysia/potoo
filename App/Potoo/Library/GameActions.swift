import PotooAppModel
import PotooInterface
import SwiftUI

extension Game {
    var primaryLabel: LocalizedStringKey {
        switch mainAction {
        case .play: "Play"
        case .install: "Install"
        case .stop: "Stop"
        case .view: "View"
        }
    }

    var primaryDescription: Text {
        switch mainAction {
        case .play: Text("Play \(name)")
        case .install: Text("Install \(name)")
        case .stop: Text("Stop Preparing \(name)")
        case .view: Text(name)
        }
    }
}

struct GameActions {
    var play: (TitleID) -> Void
    var install: (TitleID) -> Void
    var stop: (TitleID) -> Void
    var remove: (TitleID) -> Void
    var showDetail: (TitleID) -> Void
    var showSettings: (TitleID, GameSettingsRequest.Pane) -> Void
    var bringForward: () -> Void
    var quit: (TitleID) -> Void
    var showRoom: (RoomID) -> Void
    /// What this device is playing now, so a game's menu offers going back to it.
    var now: NowPlaying?

    /// What the game's main button does.
    func primary(for game: Game) {
        switch game.mainAction {
        case .play: play(game.id)
        case .install: install(game.id)
        case .stop: stop(game.id)
        case .view: showDetail(game.id)
        }
    }

    /// What a press on the game's picture or the Return key does: the main button's action, except
    /// that stopping a preparation is only ever the button's, and the picture opens the game's page.
    func open(_ game: Game) {
        if case .stop = game.mainAction { showDetail(game.id) } else { primary(for: game) }
    }
}

struct GameMenu: View {
    let game: Game
    let primary: GameActions

    var body: some View {
        ChoiceMenu(sections: primary.menu(for: game))
    }
}

extension GameActions {
    /// A game's menu, in sections: what to do with it now, its settings, and what ends or removes
    /// it. Its context menu and a controller's menu panel both show it.
    func menu(for game: Game) -> [[Choice]] {
        var now: [Choice] = []
        if let playing = self.now, playing.title == game.id {
            if playing.isRunning {
                now.append(Choice(id: "back", title: Text("Back to Game"), systemImage: "play.fill", perform: bringForward))
            }
            if let room = playing.room {
                now.append(Choice(id: "room", title: Text("Show Room"), systemImage: "person.2") { showRoom(room.id) })
            }
        } else {
            switch game.mainAction {
            case .play:
                now.append(Choice(id: "play", title: Text("Play"), systemImage: "play.fill") { play(game.id) })
            case .install:
                now.append(Choice(id: "install", title: Text("Install"), systemImage: "arrow.down") { install(game.id) })
            case .stop(let isStoppable):
                now.append(Choice(id: "stop", title: Text("Stop Preparing…"), systemImage: "stop.fill", isEnabled: isStoppable) { stop(game.id) })
                if game.canPlayWhilePreparing {
                    now.append(Choice(id: "play", title: Text("Play Installed Version"), systemImage: "play.fill") { play(game.id) })
                }
            case .view:
                break
            }
        }
        if game.hasUpdate {
            now.append(Choice(id: "update", title: Text("Update"), systemImage: "arrow.down.circle") { install(game.id) })
        }
        now.append(Choice(id: "details", title: Text("Show Details"), systemImage: "info.circle", shortcut: "i") { showDetail(game.id) })
        let settings = [
            Choice(id: "settings", title: Text("Game Settings…"), systemImage: "slider.horizontal.3") { showSettings(game.id, .settings) },
            Choice(id: "storage", title: Text("Version and Storage…"), systemImage: "internaldrive") { showSettings(game.id, .storage) },
        ]
        let ending: Choice
        if let playing = self.now, playing.title == game.id, playing.isRunning {
            ending = Choice(id: "quit", title: Text("Quit Game…"), systemImage: "xmark.circle", role: .destructive) { quit(game.id) }
        } else {
            ending = Choice(id: "remove", title: Text("Remove from This Device"), systemImage: "trash", role: .destructive) { remove(game.id) }
        }
        return [now, settings, [ending]]
    }

    /// A game's menu as a controller's menu panel.
    func menuPanel(for game: Game) -> ChoiceList {
        ChoiceList(id: "menu-\(game.id)", title: Text(game.name), choices: menu(for: game).flatMap { $0 })
    }
}
