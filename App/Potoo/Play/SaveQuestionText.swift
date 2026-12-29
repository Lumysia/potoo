import PotooAppModel
import PotooInterface
import SwiftUI

extension SaveQuestion {
    func title(in place: String) -> LocalizedStringResource {
        switch self {
        case .fork where !missing.isEmpty: "Another Save Hasn’t Arrived Yet"
        case .fork: "Which Save Do You Want to Continue?"
        case .cloudBehind: "Your Latest Save Hasn’t Arrived Yet"
        case .cloudUnknown: "\(place) Has a Save This Device Doesn’t Know Yet"
        case .cloudDamaged: "The Synced Save Can’t Be Read"
        case .cloudUnavailable: "\(place) Isn’t Available"
        }
    }

    func message(holder: LaunchPrompts.Holder, in place: String, about kind: SaveKind) -> LocalizedStringResource {
        switch kind {
        case .player: message(holder: holder, in: place)
        case .device: "\(message(holder: holder, in: place)) Everyone who plays on this device shares this save."
        }
    }

    func message(holder: LaunchPrompts.Holder, in place: String) -> LocalizedStringResource {
        switch self {
        case .fork: missing.isEmpty ? "This device and \(place) both have progress the other doesn’t. The save you don’t choose is kept as a backup." : keepingBackup(awaited.missingMessage(holder: holder, in: place))
        case .cloudBehind(let newest, _): keepingBackup(newest.behindMessage(holder: holder, in: place))
        case .cloudUnknown: "Its history hasn’t reached this device yet. Wait for it, or choose which save to continue; the other one is kept as a backup."
        case .cloudDamaged(_, let offers) where offers.isEmpty: "It may be damaged or still on its way. Wait a little and try again. If that doesn’t help, start the game on the device you played on last and continue with its save there, or start a new game on this device."
        case .cloudDamaged where !missing.isEmpty: "It may be damaged or still on its way. Wait a little and try again. If that doesn’t help, start the game on the device you played on last and continue with its save there. If you go on from here, you’ll be asked on that device the next time you play there."
        case .cloudDamaged: "It may be damaged or still on its way. Wait a little and try again, or continue with this device’s save, which then replaces it."
        case .cloudUnavailable(let reason, _): "\(reason.message)"
        }
    }

    private func keepingBackup(_ message: LocalizedStringResource) -> LocalizedStringResource {
        offers.contains(where: \.decision.replacesACopy) ? "\(message) The save you don’t continue is kept as a backup." : message
    }
}

extension SaveLineageEntry? {
    var when: String { self?.at.formatted(date: .abbreviated, time: .shortened) ?? "" }

    func missingMessage(holder: LaunchPrompts.Holder, in place: String) -> LocalizedStringResource {
        switch holder {
        case .device(let name): "\(name) has progress of its own (\(when)) that hasn’t reached \(place) yet. If you go on without it, you’ll be asked on \(name) the next time you play there."
        case .thisDevice: "A save made on this device (\(when)) isn’t here any more and it isn’t in \(place) either. If you go on without it, you’ll be asked again if it turns up."
        case .unknown: "Another of your devices has progress of its own that hasn’t reached \(place) yet. If you go on without it, you’ll be asked on that device the next time you play there."
        }
    }

    fileprivate func behindMessage(holder: LaunchPrompts.Holder, in place: String) -> LocalizedStringResource {
        switch holder {
        case .device(let name): "\(name) has newer progress (\(when)) that hasn’t reached \(place) yet. Open Potoo on \(name) so it can send it, then try again. If you go on without it, you’ll be asked on \(name) the next time you play there."
        case .thisDevice: "The newest save was made on this device (\(when)), but it isn’t here any more and it isn’t in \(place) either. If you go on without it, you’ll be asked again if it turns up."
        case .unknown: "Another of your devices has newer progress that hasn’t reached \(place) yet. Open Potoo on it so it can send it, then try again. If you go on without it, you’ll be asked on that device the next time you play there."
        }
    }
}
