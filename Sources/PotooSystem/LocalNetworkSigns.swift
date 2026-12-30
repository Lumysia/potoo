import PotooInterface

/// What the signs of a look around the local network come to. The system refuses from the moment
/// its question is on screen, so while it may be asking a refusal isn't the person's answer yet.
struct LocalNetworkSigns {
    enum Sign: Sendable {
        /// The service Potoo announced itself.
        case found
        case refused
        /// The system lets the look begin.
        case began
        /// Something else is in front, as the system's question on an iPhone and iPad.
        case left
        case cameBack
        case waited
    }

    enum Step: Hashable {
        case goOn
        /// Nil waits as long as it takes.
        case wait(Duration?)
        case answer(PermissionState)
        case lookAgain
    }

    static let patience: Duration = .seconds(3)
    static let timeToAnswer: Duration = .seconds(20)

    let isAsking: Bool
    /// Whether a question of the system's always takes the app out of the front, as it doesn't on a Mac.
    let questionsComeInFront: Bool
    private(set) var isRefused = false
    private var isAway = false

    init(isAsking: Bool, questionsComeInFront: Bool) {
        self.isAsking = isAsking
        self.questionsComeInFront = questionsComeInFront
    }

    mutating func take(_ sign: Sign) -> Step {
        switch sign {
        case .found:
            return .answer(.allowed)
        case .refused:
            guard isAsking else { return .answer(.denied) }
            guard !isRefused else { return .goOn }
            isRefused = true
            return isAway ? .goOn : .wait(questionsComeInFront ? Self.patience : Self.timeToAnswer)
        case .began:
            return isRefused ? .answer(.allowed) : .goOn
        case .left:
            isAway = true
            return .wait(nil)
        case .cameBack:
            return isAway ? .lookAgain : .goOn
        case .waited:
            guard !isAway else { return .goOn }
            return .answer(isRefused && questionsComeInFront ? .denied : .unknown)
        }
    }
}
