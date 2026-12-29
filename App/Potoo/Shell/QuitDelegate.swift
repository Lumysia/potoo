#if os(macOS)
import AppKit
import PotooAppModel

final class QuitDelegate: NSObject, NSApplicationDelegate {
    weak var app: AppModel?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let app, app.identity.burrow != nil else { return .terminateNow }
        sender.hide(nil)
        Task {
            await app.handingOver.quit()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
#endif
