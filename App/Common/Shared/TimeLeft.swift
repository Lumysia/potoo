import Foundation

extension Duration {
    var leftLine: String {
        guard self >= .seconds(60) else { return String(localized: "Less than a minute left") }
        return String(localized: "About \(formatted(.units(allowed: [.days, .hours, .minutes], width: .abbreviated, maximumUnitCount: 2))) left")
    }
}
