import Foundation
import Observation
import PotooAppModel
import PotooAssembly
import PotooInterface
#if os(macOS)
import PotooUpdates
#else
import PotooSystem
#endif

/// Starts Potoo with the process and not with a window: the system also starts it in the
/// background for a call, where no view ever appears.
@Observable
final class Launch {
    static let shared = Launch()

    enum Phase {
        case starting
        case ready(PlayersModel)
        case failed(Reason)
    }

    private(set) var phase = Phase.starting
    #if os(macOS)
    private(set) var updates: AppUpdates?
    #endif
    private var waitingLinks: [URL] = []
    private var hasBegun = false

    var players: PlayersModel? {
        if case .ready(let players) = phase { players } else { nil }
    }

    func begin() {
        guard !hasBegun else { return }
        hasBegun = true
        Task { await start() }
    }

    func tryAgain() async {
        guard case .failed = phase else { return }
        phase = .starting
        await start()
    }

    func open(_ url: URL) {
        if let players { players.open(url) } else { waitingLinks.append(url) }
    }

    private func start() async {
        #if os(macOS)
        if updates == nil { updates = .ofPotoo { self.players } }
        #endif
        let calls = Self.systemCalls
        do throws(Reason) {
            let players = PlayersModel(stacks: try Assembly.live(root: Assembly.defaultRoot, deviceClass: .current, engines: Flavour.engines, hasICloud: Flavour.hasICloud, firstPlayerName: String(localized: "Player 1"), pictures: PlayerPictureRenderer(), calls: calls))
            phase = .ready(players)
            waitingLinks.forEach(players.open)
            waitingLinks = []
            WorkKeeper.shared.follow(players)
            Task { await players.run(calls: calls, serve: NoticeDelegate.shared.serve) }
            await players.start(resuming: Self.route)
        } catch {
            Log("startup").problem("phase=open reason=\(error)")
            phase = .failed(error)
            #if os(iOS)
            await calls?.turnAway()
            #endif
        }
    }

    private static var systemCalls: (any SystemCalls)? {
        #if os(iOS)
        LiveSystemCalls.ofThisCopy
        #else
        nil
        #endif
    }

    private static var route: AppRoute? {
        UserDefaults.standard.string(forKey: "PotooRoute").flatMap(URL.init(string:)).flatMap { try? AppRoute(url: $0) }
    }
}
