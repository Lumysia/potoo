import Foundation
import PotooInterface

public enum AppSection: String, Hashable, Sendable, CaseIterable {
    case library
}

public enum AppRoute: Hashable, Sendable {
    case section(AppSection)

    public static let scheme = RoomPass.linkScheme

    public init(url: URL) throws(Reason) {
        guard url.scheme == Self.scheme, let host = url.host() else { throw .malformed }
        if let section = AppSection(rawValue: host), url.pathComponents.filter({ $0 != "/" }).isEmpty {
            self = .section(section)
            return
        }
        throw .malformed
    }

    public var url: URL {
        switch self {
        case .section(let section): URL(string: "\(Self.scheme)://\(section.rawValue)")!
        }
    }
}
