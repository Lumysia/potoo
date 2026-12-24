import BurrowCore
import PotooAppModel
import PotooInterface
import SwiftUI

extension DeviceDetails {
    var kindText: String {
        switch deviceClass {
        case .iPhone: "iPhone"
        case .iPad: "iPad"
        case .mac: "Mac"
        }
    }

    var systemText: String {
        let name = switch deviceClass {
        case .iPhone: "iOS"
        case .iPad: "iPadOS"
        case .mac: "macOS"
        }
        return "\(name) \(os)"
    }

    var addedText: String {
        String(localized: "Added \(linked.formatted(.dateTime.month().day().year()))")
    }
}

extension DeviceEntry {
    var marks: String? {
        var parts: [String] = []
        if device.isThisDevice { parts.append(String(localized: "This Device")) }
        if device.isKeeper { parts.append(String(localized: "Main Device")) }
        if !device.isThisDevice {
            switch device.presence {
            case .online: parts.append(String(localized: "Online"))
            case .offline(let seen?): parts.append(String(localized: "Last seen \(seen.formatted(.relative(presentation: .named)))"))
            case .offline(nil): break
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var about: String? {
        details.map { "\($0.kindText) · \($0.systemText) · \($0.addedText)" }
    }
}

extension AppModel {
    func ownDevice(of seat: Seat) -> Device? {
        guard let burrow = identity.burrow, seat.person.rawValue == burrow.identity.me.description else { return nil }
        return burrow.identity.devices.all.first { $0.id.description == seat.device.rawValue }
    }
}
