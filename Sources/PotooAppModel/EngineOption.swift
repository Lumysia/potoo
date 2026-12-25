import PotooInterface

/// One row of a menu of engine versions. Each version has one row; the tagged one is chosen by
/// following whoever moves it on, and any other keeps to that version.
public struct EngineOption<Choice: Hashable & Sendable>: Hashable, Sendable, Identifiable {
    public var name: String
    public var choice: Choice
    public var tag: EngineTag?

    public init(name: String, choice: Choice, tag: EngineTag? = nil) {
        self.name = name
        self.choice = choice
        self.tag = tag
    }

    public var id: Choice { choice }
}

public enum EngineTag: Hashable, Sendable {
    /// What the build host builds with, whichever that becomes.
    case host
    /// The newest version, whenever one is added.
    case newest
}

extension [EngineVersion] {
    /// A row for each, newest first.
    func options<Choice>(following followed: String?, tagged tag: EngineTag, as follow: Choice, pinning pin: (String) -> Choice) -> [EngineOption<Choice>] {
        reversed().map { version in
            version.commit == followed
                ? EngineOption(name: version.name, choice: follow, tag: tag)
                : EngineOption(name: version.name, choice: pin(version.commit))
        }
    }
}
