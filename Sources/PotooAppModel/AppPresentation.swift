import BurrowCore
import PotooInterface

nonisolated public enum GameConfirmation: Hashable, Sendable {
    case install(Game)
    case remove(Game)
    case stop(Game)
    case quit(Game)
    case linked(AppRoute)
}

public enum AppPresentation: Hashable, Identifiable, Sendable {
    case me
    case identity
    /// What the player asked for waits until their identity is open.
    case identityOpening
    case play(PlayModel.Panel)
    case downloads(AppSection)
    case buildHosts
    case addFriend(FriendCode?)
    case addBuildHost(FriendCode?)
    case newMoment
    case bell
    case devices
    case gameSigning
    case gameSettings(GameSettingsRequest)
    case profile(PersonRef)
    case call
    case playTogether(InviteChat?)
    case confirmation(GameConfirmation)

    public var id: Self { self }
}
