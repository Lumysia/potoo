#if os(macOS)
import AppKit
import PotooAppModel
import PotooAssembly
import PotooUpdates

extension UpdateOffer {
    static let ofPotoo = UpdateOffer(hasFeed: Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil, team: Assembly.signingTeam)
}

extension AppUpdates {
    static func ofPotoo(players: @escaping @MainActor () -> PlayersModel?) -> AppUpdates? {
        guard UpdateOffer.ofPotoo == .releases else { return nil }
        return AppUpdates(isBusy: { await players()?.isBusy() ?? false }, waits: asksToWait)
    }

    private static func asksToWait() -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "Potoo Is Still Busy")
        alert.informativeText = String(localized: "Updating now stops your game, takes you out of your room and interrupts downloads and builds. Potoo can also wait and update once they’re done.")
        alert.addButton(withTitle: String(localized: "Update When Done"))
        alert.addButton(withTitle: String(localized: "Update Now"))
        return alert.runModal() == .alertFirstButtonReturn
    }
}
#endif
