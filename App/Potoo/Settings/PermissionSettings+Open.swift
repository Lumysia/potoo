import PotooInterface
import SwiftUI
#if os(macOS)
import ServiceManagement
#endif

extension PermissionSettings {
    func open(with openURL: OpenURLAction) {
        #if os(macOS)
        let link: String
        switch self {
        case .macLoginItems: return SMAppService.openSystemSettingsLoginItems()
        case .notifications: link = "com.apple.Notifications-Settings.extension?id=\(Bundle.main.bundleIdentifier ?? "")"
        case .macPrivacy(let list): link = "com.apple.settings.PrivacySecurity.extension?\(list)"
        case .ofTheApp: link = "com.apple.settings.PrivacySecurity.extension"
        }
        let page = URL(string: "x-apple.systempreferences:" + link)
        #else
        let page = URL(string: self == .notifications ? UIApplication.openNotificationSettingsURLString : UIApplication.openSettingsURLString)
        #endif
        if let page { openURL(page) }
    }
}
