#if os(macOS)
import AppKit
import PotooAppModel

final class QuitDelegate: NSObject, NSApplicationDelegate {
    weak var app: AppModel?

    /// Opened at login, Potoo is there to ring other devices, so its window waits for the Dock.
    /// SwiftUI may show that window only after this call, hence the second time.
    func applicationDidFinishLaunching(_ notification: Notification) {
        let launch = NSAppleEventManager.shared().currentAppleEvent
        guard launch?.eventID == kAEOpenApplication, launch?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem else { return }
        NSApp.hide(nil)
        DispatchQueue.main.async { NSApp.hide(nil) }
    }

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
