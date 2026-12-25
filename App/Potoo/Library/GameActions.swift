import PotooAppModel
import PotooInterface
import SwiftUI

extension Game.MainAction {
    var label: LocalizedStringKey {
        switch self {
        case .play: "Play"
        case .install: "Install"
        case .stop: "Stop"
        case .view: "View"
        case .starting: "Starting…"
        case .bringForward: "Back to Game"
        case .showRoom: "Show Room"
        }
    }

    var symbol: String {
        switch self {
        case .play, .bringForward: "play.fill"
        case .install: "arrow.down"
        case .stop: "stop.fill"
        case .view: "info.circle.fill"
        case .starting: "hourglass"
        case .showRoom: "person.2.fill"
        }
    }

    func description(of game: Game) -> Text {
        switch self {
        case .play: Text("Play \(game.name)")
        case .install: Text("Install \(game.name)")
        case .stop: Text("Stop Preparing \(game.name)")
        case .view: Text(game.name)
        case .starting, .bringForward, .showRoom: Text(label)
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
    var showRoom: (RoomRef) -> Void
    var now: NowPlaying?

    func mainAction(of game: Game) -> Game.MainAction {
        game.mainAction(now: now)
    }

    func primary(for game: Game) {
        perform(mainAction(of: game), on: game.id)
    }

    func coverAction(of game: Game) -> Game.MainAction {
        game.coverAction(now: now)
    }

    func open(_ game: Game) {
        perform(coverAction(of: game), on: game.id)
    }

    func perform(_ action: Game.MainAction, on title: TitleID) {
        guard action.isEnabled else { return }
        switch action {
        case .play: play(title)
        case .install: install(title)
        case .stop: stop(title)
        case .view: showDetail(title)
        case .starting: break
        case .bringForward: bringForward()
        case .showRoom(let room): showRoom(room)
        }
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
    func menu(for game: Game) -> [[Choice]] {
        var now: [Choice] = []
        if let playing = self.now, playing.title == game.id {
            if playing.isRunning, !playing.isStarting {
                now.append(Choice(id: "back", title: Text("Back to Game"), systemImage: "play.fill", perform: bringForward))
            }
            if let room = playing.room {
                now.append(Choice(id: "room", title: Text("Show Room"), systemImage: "person.2") { showRoom(room.id) })
            }
        } else {
            switch mainAction(of: game) {
            case .play:
                now.append(Choice(id: "play", title: Text("Play"), systemImage: "play.fill") { play(game.id) })
            case .install:
                now.append(Choice(id: "install", title: Text("Install"), systemImage: "arrow.down") { install(game.id) })
            case .stop(let isStoppable):
                now.append(Choice(id: "stop", title: Text("Stop Preparing…"), systemImage: "stop.fill", isEnabled: isStoppable) { stop(game.id) })
                if game.canPlayWhilePreparing {
                    now.append(Choice(id: "play", title: Text("Play Installed Version"), systemImage: "play.fill") { play(game.id) })
                }
            case .view, .starting, .bringForward, .showRoom:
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

    func menuPanel(for game: Game) -> ChoiceList {
        ChoiceList(id: "menu-\(game.id)", title: Text(game.name), choices: menu(for: game).flatMap { $0 })
    }
}
