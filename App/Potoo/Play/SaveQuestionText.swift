import PotooInterface
import SwiftUI

extension SaveQuestion {
    var title: LocalizedStringResource {
        switch self {
        case .fork: "Which Save Do You Want to Continue?"
        case .cloudBehind: "Your Latest Save Hasn’t Arrived Yet"
        case .cloudUnknown: "iCloud Has a Save This Device Doesn’t Know Yet"
        case .cloudUnavailable: "iCloud Isn’t Available"
        }
    }

    var message: LocalizedStringResource {
        switch self {
        case .fork: "This device and iCloud both have progress the other doesn’t. The save you don’t choose is kept as a backup."
        case .cloudBehind: "Another device saved newer progress and iCloud is still bringing it here. Wait for it, or play offline with this device’s save and choose between the two next time."
        case .cloudUnknown: "Its history hasn’t reached this device yet. Wait for it, or choose which save to continue; the other one is kept as a backup."
        case .cloudUnavailable(let reason): "\(reason.message)"
        }
    }
}
