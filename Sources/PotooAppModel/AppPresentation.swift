import PotooInterface

/// What the window asks the player to confirm before it happens: what a game's menu starts, or
/// what a link from outside the app wants.
nonisolated public enum GameConfirmation: Hashable, Sendable {
    case install(Game)
    case remove(Game)
    case stop(Game)
    case quit(Game)
    case linked(AppRoute)
}

/// What the app's window shows over its sections. It shows one at a time.
public enum AppPresentation: Hashable, Identifiable, Sendable {
    case me
    case identity
    case play(PlayModel.Panel)
    /// The downloads list, opened from the button of this section.
    case downloads(AppSection)
    case addGame
    case addFriend
    case newMoment
    case gameSettings(GameSettingsRequest)
    case profile(PersonID)
    case confirmation(GameConfirmation)

    public var id: Self { self }
}
