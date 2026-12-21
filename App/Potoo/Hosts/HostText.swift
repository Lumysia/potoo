import Foundation
import PotooAppModel

extension HostEntry {
    var text: String {
        switch state {
        case .working(let running, let waiting) where running > 0 && waiting > 0: String(localized: "Building · \(waiting) waiting")
        case .working(let running, _) where running > 0: String(localized: "Building")
        case .working(_, let waiting): String(localized: "\(waiting) waiting")
        case .ready: String(localized: "Online")
        case .connecting: String(localized: "Connecting…")
        case .offline: String(localized: "Offline")
        }
    }
}
