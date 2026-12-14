import PotooAppModel
import PotooFakes
import PotooInterface
import PotooTestWorld
import SwiftUI
import Testing
@testable import Potoo
#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
struct ScreenTour {
    struct Screen: Sendable, CustomStringConvertible {
        let name: String
        let world: TestWorld.World
        let route: AppRoute?
        var libraryPath: [LibraryDestination] = []
        var playing: TitleID?
        var asksWhoPlays = false
        var overlay = false

        var description: String { name }
    }

    nonisolated static let screens: [Screen] = [
        Screen(name: "home", world: .preview, route: .section(.home)),
        Screen(name: "home-empty", world: .empty, route: .section(.home)),
        Screen(name: "library", world: .preview, route: .section(.library)),
        Screen(name: "library-empty", world: .empty, route: .section(.library)),
        Screen(name: "game", world: .preview, route: .game(FakeSamples.lanternValley.title)),
        Screen(name: "game-building", world: .preview, route: .game(FakeSamples.harborRacers.title)),
        Screen(name: "game-settings", world: .preview, route: .section(.library), libraryPath: [.game(FakeSamples.lanternValley.title), .gameSettings(FakeSamples.lanternValley.title)]),
        Screen(name: "downloads", world: .preview, route: .downloads),
        Screen(name: "add-game", world: .standard, route: .addGame),
        Screen(name: "identity", world: .empty, route: .addGame),
        Screen(name: "play-panel", world: .preview, route: nil, playing: FakeSamples.lanternValley.title),
        Screen(name: "in-game-overlay", world: .preview, route: nil, playing: FakeSamples.lanternValley.title, overlay: true),
        Screen(name: "friends", world: .preview, route: .section(.friends)),
        Screen(name: "moments", world: .preview, route: .section(.moments)),
        Screen(name: "search", world: .preview, route: .section(.search)),
        Screen(name: "me", world: .preview, route: .me),
        Screen(name: "me-local", world: .empty, route: .me),
        Screen(name: "who-plays", world: .preview, route: nil, asksWhoPlays: true),
    ]

    /// The device's players in every screen: the world's own player first, and a local one.
    nonisolated static func players(online: Bool) -> [Player] {
        [
            Player(id: "player-1", name: "Mira", avatar: PlayerAvatar(animal: "hare", color: "orange"), person: online ? FakeScenario.player : nil, added: Date(timeIntervalSince1970: 1)),
            Player(id: "player-2", name: "Ines", avatar: PlayerAvatar(animal: "cat", color: "teal"), slot: UserSlot(rawValue: 2)!, added: Date(timeIntervalSince1970: 2)),
        ]
    }

    @Test(arguments: screens)
    func capture(_ screen: Screen) async throws {
        let environment = ProcessInfo.processInfo.environment
        let folder = URL(fileURLWithPath: environment["POTOO_SCREENS_OUT"] ?? NSTemporaryDirectory()).appendingPathComponent("PotooScreens", isDirectory: true)
        let variant = environment["POTOO_SCREENS_VARIANT"] ?? "light"
        let deviceClass = DeviceClass.current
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

        let window = try TourWindow(showing: PlayersRoot(players: players), variant: variant)
        defer { window.close() }

        try await Task.sleep(for: .milliseconds(600))
        if let route = screen.route { model?.open(route) }
        if !screen.libraryPath.isEmpty { model?.paths[.library] = screen.libraryPath }
        if let title = screen.playing { await model?.play.play(title) }
        if screen.overlay {
            await model?.play.playOffline()
            await (model?.services.sessions as? FakePlaySessions)?.requestOverlay()
        }
        try await Task.sleep(for: .seconds(2))

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try window.png().write(to: folder.appendingPathComponent("\(TourWindow.device).\(variant).\(screen.name).png"))
    }
}

#if os(macOS)
@MainActor
private struct TourWindow {
    static let device = "Mac"
    let window: NSWindow

    init(showing view: some View, variant: String) throws {
        window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 1100, height: 760), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: variant == "dark" ? .darkAqua : .aqua)
        window.contentViewController = NSHostingController(rootView: view)
        window.setContentSize(NSSize(width: 1100, height: 760))
        window.orderFrontRegardless()
    }

    func close() {
        window.close()
    }

    func png() throws -> Data {
        let origin = window.frame.origin
        let windows = NSApp.orderedWindows.reversed().filter { $0.isVisible && ($0 === window || window.frame.intersects($0.frame)) }
        let image = NSImage(size: window.frame.size)
        image.lockFocus()
        for shown in windows {
            guard let view = shown.contentView?.superview ?? shown.contentView,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            rep.draw(in: NSRect(origin: NSPoint(x: shown.frame.minX - origin.x, y: shown.frame.minY - origin.y), size: shown.frame.size))
        }
        image.unlockFocus()
        let tiff = try #require(image.tiffRepresentation)
        return try #require(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
    }
}
#else
@MainActor
private struct TourWindow {
    static var device: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }
    let window: UIWindow

    init(showing view: some View, variant: String) throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = variant == "dark" ? .dark : .light
        // A trait override reaches presented sheets too; a SwiftUI environment value would stop at them.
        window.traitOverrides.preferredContentSizeCategory = variant == "large-text" ? .accessibilityLarge : .large
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
    }

    func close() {
        InGameOverlayWindow.shared.hide()
        window.isHidden = true
    }

    func png() throws -> Data {
        let above = InGameOverlayWindow.shared.window
        above?.overrideUserInterfaceStyle = window.overrideUserInterfaceStyle
        above?.traitOverrides.preferredContentSizeCategory = window.traitOverrides.preferredContentSizeCategory
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            for shown in [window, above].compactMap(\.self) {
                _ = shown.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
        }
        return try #require(image.pngData())
    }
}
#endif
