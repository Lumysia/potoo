import PotooInterface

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
    case host
    case newest
}

extension [EngineVersion] {
    func options<Choice>(following followed: String?, tagged tag: EngineTag, as follow: Choice, pinning pin: (String) -> Choice) -> [EngineOption<Choice>] {
        reversed().map { version in
            version.commit == followed
                ? EngineOption(name: version.name, choice: follow, tag: tag)
                : EngineOption(name: version.name, choice: pin(version.commit))
        }
    }
}
