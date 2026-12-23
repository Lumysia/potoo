import ImageIO
import PotooAppModel
import PotooInterface
import SwiftUI

/// A game in the Library's list: its cover, name and where it stands, and one button for what
/// to do with it next.
struct GameRow: View {
    let game: Game
    let primary: GameActions
    var isSelected = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        layout {
            HStack(spacing: 12) {
                Button {
                    primary.showDetail(game.id)
                } label: {
                    GameCover(game: game)
                }
                .buttonStyle(ArtworkPressStyle())
                .accessibilityHidden(true)
                .frame(width: 62)
                .coverTransitionSource(game.id)
                .updateBadge(for: game, size: 20)
                .inputFocus(isSelected, .lift)
                NavigationLink(value: LibraryDestination.game(game.id)) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(game.name).font(.headline).lineLimit(3)
                        GameStatus(game: game)
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text("Shows details"))
            }
            Button {
                primary.primary(for: game)
            } label: {
                Text(game.primaryLabel)
                    .fontWeight(.semibold)
                    .frame(minWidth: 48)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .disabled(!game.mainAction.isEnabled)
            .padding(.vertical, 6)
            .contentShape(.rect)
            .accessibilityLabel(game.primaryDescription)
        }
        .gameContextMenu(game, primary: primary)
    }
}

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

struct CoverButton: View {
    let game: Game
    let primary: GameActions
    var body: some View {
        Button {
            primary.open(game)
        } label: {
            GameCover(game: game)
        }
        .buttonStyle(ArtworkPressStyle())
        .updateBadge(for: game, size: 22)
        .accessibilityLabel(game.primaryDescription)
        .accessibilityValue(game.hasUpdate ? Text("Update Available") : Text(""))
    }
}

/// How a game's art answers a press wherever it is a button: it gives a little and dims.
struct ArtworkPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.966 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(reduceMotion ? nil : .spring(duration: configuration.isPressed ? 0.16 : 0.32), value: configuration.isPressed)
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

/// A game's decoded picture, shared by every view that shows the same file, so a cover is on
/// screen at once when its page opens and never decoded twice.
@MainActor
struct GameArtwork {
    private static let images: NSCache<NSURL, CGImage> = {
        let cache = NSCache<NSURL, CGImage>()
        cache.totalCostLimit = 48 * 1024 * 1024
        return cache
    }()
    private static var loading: [URL: Task<CGImage?, Never>] = [:]
    private var file: URL?
    private var decoded: CGImage?

    func image(for url: URL?) -> CGImage? {
        guard let url else { return nil }
        return file == url ? decoded : Self.images.object(forKey: url as NSURL)
    }

    func isMissing(_ url: URL?) -> Bool {
        url == nil || (file == url && decoded == nil)
    }

    static func read(_ url: URL?) async -> GameArtwork {
        guard let url else { return GameArtwork() }
        if let image = images.object(forKey: url as NSURL) {
            return GameArtwork(file: url, decoded: image)
        }
        if let task = loading[url] {
            return GameArtwork(file: url, decoded: await task.value)
        }
        let task = Task { await decode(url) }
        loading[url] = task
        let image = await task.value
        loading[url] = nil
        if let image {
            images.setObject(image, forKey: url as NSURL, cost: image.bytesPerRow * image.height)
        }
        return GameArtwork(file: url, decoded: image)
    }

    @concurrent
    private nonisolated static func decode(_ file: URL) async -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }
}

extension View {
    func gameArtwork(_ file: URL?, into state: Binding<GameArtwork>) -> some View {
        task(id: file) {
            let artwork = await GameArtwork.read(file)
            guard !Task.isCancelled else { return }
            state.wrappedValue = artwork
        }
    }
}

struct GameCover: View {
    let game: Game
    static let defaultRadius: CGFloat = 16
    var cornerRadius: CGFloat = Self.defaultRadius

    @State private var artwork = GameArtwork()

    var body: some View {
        let image = artwork.image(for: game.cover)
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        shape
            .fill(game.tint.gradient)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                        .transition(.opacity)
                } else if artwork.isMissing(game.cover) {
                    Text(monogram)
                        .font(.system(size: 48, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.onFill.opacity(0.9))
                        .minimumScaleFactor(0.25)
                        .padding(cornerRadius)
                }
            }
            .clipShape(shape)
            .gameArtwork(game.cover, into: $artwork)
            .accessibilityHidden(true)
    }

    private var monogram: String {
        game.name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined()
    }
}

/// A game's cover where only its title is known (an invitation, a room): the library's cover when
/// the game is here, a controller glyph when it isn't.
struct TitleArtwork: View {
    let title: TitleID
    var cornerRadius: CGFloat = GameCover.defaultRadius
    @Environment(AppModel.self) private var app

    var body: some View {
        if let game = app.library.games.first(where: { $0.id == title }) {
            GameCover(game: game, cornerRadius: cornerRadius)
        } else {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(.fill.secondary)
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    Image(systemName: "gamecontroller.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
                .accessibilityHidden(true)
        }
    }
}

/// A game's image (its cover unless another is given) stretched and blurred to fill a backdrop,
/// or its tint while it has none.
struct CoverBackdrop: View {
    let game: Game
    let file: URL?

    init(game: Game, file: URL? = nil) {
        self.game = game
        self.file = file ?? game.cover
    }

    @State private var artwork = GameArtwork()

    var body: some View {
        let image = artwork.image(for: file)
        Rectangle()
            .fill(game.tint.gradient)
            .overlay {
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .blur(radius: 48, opaque: true)
                        .transition(.opacity)
                }
            }
            .clipped()
            .gameArtwork(file, into: $artwork)
            .accessibilityHidden(true)
    }
}

extension Game {
    var tint: Color { id.tint }
}

extension TitleID {
    var tint: Color {
        let hash = rawValue.unicodeScalars.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1.value)) &* 0x100_0000_01b3 }
        return Color(hue: Double(hash % 360) / 360, saturation: 0.55, brightness: 0.75)
    }
}

/// Where a game stands. The game's own page leaves out what its Details already say (when it was last played), the ready state its Play button shows and the update's size, which it says beside Update.
struct GameStatus: View {
    let game: Game
    var isHeader = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Group {
                if let preparation = game.install.preparation {
                    PreparationSummary(preparation: preparation)
                } else if !game.isInstalled {
                    Text("Not on This Device")
                } else if game.install.blocked != nil {
                    Text("Can’t Play on This Device")
                } else if let update = game.install.update {
                    if !isHeader, let estimate = update.estimate {
                        Text("Update Available · \(estimate.download, format: .byteCount(style: .file))")
                    } else {
                        Text("Update Available")
                    }
                } else if !isHeader, let lastPlayed = game.lastPlayed {
                    Text("Played \(lastPlayed, format: .relative(presentation: .named))")
                } else if !isHeader {
                    Text("Ready to Play")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineLimit(2)
            if let preparation = game.install.preparation {
                PreparationProgress(preparation: preparation)
            }
        }
    }
}
