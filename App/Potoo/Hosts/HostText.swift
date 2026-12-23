import Foundation
import PotooAppModel
import PotooInterface

extension HostEntry {
    var text: String {
        switch state {
        case .working(let running, let waiting) where running > 0 && waiting > 0: String(localized: "Building · \(waiting) waiting")
        case .working(let running, _) where running > 0: String(localized: "Building")
        case .working(_, let waiting): String(localized: "\(waiting) waiting")
        case .paused(let waiting) where waiting > 0: String(localized: "Paused while a game plays · \(waiting) waiting")
        case .paused: String(localized: "Paused while a game plays")
        case .ready: String(localized: "Online")
        case .connecting: String(localized: "Connecting…")
        case .offline: String(localized: "Offline")
        }
    }
}

extension BuildHost {
    /// What a build folder's row says under its name: that it is one, which folder, and its size.
    var folderText: String {
        guard case .buildFolder(let name, let bytes) = origin else { return "" }
        return String(localized: "Build Folder · \(name) · \(bytes.formatted(.byteCount(style: .file)))")
    }
}
