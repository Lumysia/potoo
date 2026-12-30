/// A kind of file games come in, told by its name's ending. An engine's builder says which it takes
/// and reads them itself, so formats of two platforms may share an ending.
public struct PackageFormat: Hashable, Sendable {
    public let name: String
    public let endings: Set<String>

    public init(_ name: String, endings: Set<String>) {
        self.name = name
        self.endings = endings
    }
}

extension Sequence where Element == PackageFormat {
    /// The format of the file called `fileName`; nil when it is none of these.
    public func format(of fileName: String) -> PackageFormat? {
        guard let dot = fileName.lastIndex(of: "."), dot > fileName.startIndex else { return nil }
        let ending = fileName[dot...].dropFirst().lowercased()
        return first { $0.endings.contains(ending) }
    }
}
