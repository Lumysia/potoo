import PotooAppModel
import PotooFakes
import PotooInterface
import PotooTestWorld
import SwiftUI
import Testing
import UIKit
@testable import Potoo

@MainActor
struct ScreenTour {
    struct Screen: Sendable, CustomStringConvertible {
        let name: String
        let world: TestWorld.World
        let route: AppRoute?
        var playing: TitleID?
        var asksWhoPlays = false

        var description: String { name }
    }

    nonisolated static let screens: [Screen] = [
        Screen(name: "library", world: .preview, route: .section(.library)),
        Screen(name: "library-empty", world: .empty, route: .section(.library)),
        Screen(name: "game", world: .preview, route: .game(FakeSamples.lanternValley.title)),
        Screen(name: "game-building", world: .preview, route: .game(FakeSamples.harborRacers.title)),
        Screen(name: "downloads", world: .preview, route: .downloads),
        Screen(name: "add-game", world: .standard, route: .addGame),
        Screen(name: "identity", world: .empty, route: .addGame),
        Screen(name: "play-panel", world: .preview, route: nil, playing: FakeSamples.lanternValley.title),
        Screen(name: "friends", world: .preview, route: .section(.friends)),
        Screen(name: "moments", world: .preview, route: .section(.moments)),
        Screen(name: "me", world: .preview, route: .section(.me)),
        Screen(name: "me-local", world: .empty, route: .section(.me)),
        Screen(name: "who-plays", world: .preview, route: nil, asksWhoPlays: true),
    ]

    /// The device's players in every screen: the world's own player first, and a local one.
    nonisolated static func players(online: Bool) -> [Player] {
        [
            Player(id: "player-1", name: "Mira", avatar: PlayerAvatar(animal: "hare", color: "orange"), person: online ? FakeScenario.player : nil, added: Date(timeIntervalSince1970: 1)),
            Player(id: "player-2", name: "Ines", avatar: PlayerAvatar(animal: "cat", color: "teal"), added: Date(timeIntervalSince1970: 2)),
        ]
    }

    @Test(arguments: screens)
    func capture(_ screen: Screen) async throws {
        let environment = ProcessInfo.processInfo.environment
        let folder = URL(fileURLWithPath: environment["POTOO_SCREENS_OUT"] ?? NSTemporaryDirectory()).appendingPathComponent("PotooScreens", isDirectory: true)
        let variant = environment["POTOO_SCREENS_VARIANT"] ?? "light"
        let deviceClass: DeviceClass = UIDevice.current.userInterfaceIdiom == .pad ? .iPad : .iPhone
        let world = screen.world
        let stacks = TestStacks(players: Self.players(online: world != .empty), deviceClass: deviceClass) { player throws(Reason) in
            let services = try await TestWorld.services(player.id == "player-1" ? world : .empty, deviceClass: deviceClass)
            return await MainActor.run {
                var opened = services
                opened.player = player
                return opened
            }
        }
        try await stacks.players.setAsksAtLaunch(screen.asksWhoPlays)
        let players = PlayersModel(stacks: stacks)
        await players.start()
        let model = players.app
        let running = Task { await model?.run() }
        defer { running.cancel() }

        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = variant == "dark" ? .dark : .light
        // A trait override reaches presented sheets too; a SwiftUI environment value would stop at them.
        window.traitOverrides.preferredContentSizeCategory = variant == "large-text" ? .accessibilityLarge : .large
        window.rootViewController = UIHostingController(rootView: PlayersRoot(players: players))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        try await Task.sleep(for: .milliseconds(600))
        if let route = screen.route { model?.open(route) }
        if let title = screen.playing { await model?.play.play(title) }
        try await Task.sleep(for: .seconds(2))

        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        try #require(image.pngData()).write(to: folder.appendingPathComponent("\(device).\(variant).\(screen.name).png"))
    }
}
