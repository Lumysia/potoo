import Foundation
import PotooInterface

public struct PackageSource: Hashable, Sendable {
    public var url: URL
    public var format: PackageFormat

    public init(url: URL, format: PackageFormat) {
        self.url = url
        self.format = format
    }
}
