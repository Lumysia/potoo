import Foundation

public enum PackageFormat: String, CaseIterable, Sendable {
    case nsp, xci, nup

    public static let nintendoSwitch: Set<PackageFormat> = [.nsp, .xci]

    public init?(fileName: String) {
        let ending = (fileName as NSString).pathExtension.lowercased()
        guard let format = Self.allCases.first(where: { $0.fileExtensions.contains(ending) }) else { return nil }
        self = format
    }

    var fileExtensions: Set<String> {
        switch self {
        case .nsp: ["nsp", "nsz"]
        case .xci: ["xci", "xcz"]
        case .nup: ["nup"]
        }
    }
}

public struct PackageSource: Hashable, Sendable {
    public var url: URL
    public var format: PackageFormat

    public init(url: URL, format: PackageFormat) {
        self.url = url
        self.format = format
    }
}
