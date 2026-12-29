#if os(macOS)
import AppKit
import PotooAppModel
import PotooUpdates

extension AppUpdates {
    static func ofPotoo(players: @escaping @MainActor () -> PlayersModel?) -> AppUpdates? {
        guard UpdateOffer.running == .feed else { return nil }
        return AppUpdates(isBusy: { await players()?.isBusy() ?? false }, waits: asksToWait)
    }

    private static func asksToWait() -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "Potoo Is Still Busy")
        alert.informativeText = String(localized: "Updating now stops your game, takes you out of your room and interrupts downloads. Potoo can also wait and update once they’re done.")
        alert.addButton(withTitle: String(localized: "Update When Done"))
        alert.addButton(withTitle: String(localized: "Update Now"))
        return alert.runModal() == .alertFirstButtonReturn
    }
}
#endif
