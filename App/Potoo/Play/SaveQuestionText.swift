import PotooAppModel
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
        message(holder: .unknown)
    }

    /// The question's message, which for a device's save also says whose it is: the answer
    /// changes it for every player here.
    func message(holder: LaunchPrompts.Holder, about kind: SaveKind) -> LocalizedStringResource {
        switch kind {
        case .player: message(holder: holder)
        case .device: "\(message(holder: holder)) Everyone who plays on this device shares this save."
        }
    }

    func message(holder: LaunchPrompts.Holder) -> LocalizedStringResource {
        switch self {
        case .fork: "This device and iCloud both have progress the other doesn’t. The save you don’t choose is kept as a backup."
        case .cloudBehind(let newest, _): Self.waiting(for: newest, held: holder)
        case .cloudUnknown: "Its history hasn’t reached this device yet. Wait for it, or choose which save to continue; the other one is kept as a backup."
        case .cloudUnavailable(let reason): "\(reason.message)"
        }
    }

    private static func waiting(for newest: SaveLineageEntry?, held: LaunchPrompts.Holder) -> LocalizedStringResource {
        let when = newest?.at.formatted(date: .abbreviated, time: .shortened) ?? ""
        switch held {
        case .device(let name):
            return "\(name) has newer progress (\(when)) that hasn’t reached iCloud yet. Open Potoo on \(name) so it can send it, then try again. Playing offline uses this device’s save, and you choose between the two next time."
        case .thisDevice:
            return "The newest save was made on this device (\(when)), but it isn’t here any more and iCloud doesn’t have it. Playing offline uses the save this device has, and you choose between the two next time."
        case .unknown:
            return "Another of your devices has newer progress that hasn’t reached iCloud yet. Open Potoo on it so it can send it, then try again. Playing offline uses this device’s save, and you choose between the two next time."
        }
    }
}
