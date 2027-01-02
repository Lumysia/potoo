import BurrowCore
import Foundation
import PotooInterface

nonisolated public enum AppSection: String, Hashable, Sendable, CaseIterable {
    case home
    case friends
    case activity
    case library
}

nonisolated public enum LibraryDestination: Hashable, Sendable {
    case game(TitleID)
    case playRecord(TitleID)
    case scores(TitleID)
    case gameSettings(TitleID, pane: GameSettingsRequest.Pane = .settings)

    public var title: TitleID {
        switch self {
        case .game(let title), .playRecord(let title), .scores(let title), .gameSettings(let title, _): title
        }
    }
}

nonisolated public struct GameSettingsRequest: Hashable, Identifiable, Sendable {
    public enum Pane: Hashable, Sendable {
        case settings, storage, saves, mods, cheats, valueSearch, amiibo
    }

    public var title: TitleID
    public var pane: Pane

    public var id: TitleID { title }

    public init(title: TitleID, pane: Pane = .settings) {
        self.title = title
        self.pane = pane
    }
}

nonisolated public enum AppRoute: Hashable, Sendable {
    case section(AppSection)
    case me
    case game(TitleID)
    case downloads
    case buildHosts
    case addFriend(FriendCode?)
    case addBuildHost(FriendCode?)
    case newMoment
    case bell
    case devices
    case play(TitleID)
    case join(RoomPass)
    case friend(PersonRef)
    case chat(PersonRef)
    case groupChat(GroupRef)
    case moment(MomentID)
    case room(RoomRef)

    public static let scheme = RoomPass.linkScheme

    public init(url: URL) throws(Reason) {
        guard url.scheme == Self.scheme, let host = url.host() else { throw .malformed }
        let path = url.pathComponents.filter { $0 != "/" }
        switch (host, path.count) {
        case ("game", 1): self = .game(TitleID(path[0]))
        case ("play", 1): self = .play(TitleID(path[0]))
        case ("join", 1): self = .join(try RoomPass(link: url))
        case ("friend", 1): self = .friend(PersonRef(path[0]))
        case ("chat", 1): self = .chat(PersonRef(path[0]))
        case ("group-chat", 1): self = .groupChat(GroupRef(path[0]))
        case ("room", 1): self = .room(RoomRef(path[0]))
        case ("downloads", 0): self = .downloads
        case ("build-hosts", 0): self = .buildHosts
        case ("add-friend", 0): self = .addFriend(nil)
        case ("add-friend", 1): self = .addFriend(try Self.friendCode(path[0]))
        case ("add-build-host", 0): self = .addBuildHost(nil)
        case ("add-build-host", 1): self = .addBuildHost(try Self.friendCode(path[0]))
        case ("new-moment", 0): self = .newMoment
        case ("bell", 0): self = .bell
        case ("devices", 0): self = .devices
        case ("moment", 1):
            guard let moment = MomentID(path[0]) else { throw .malformed }
            self = .moment(moment)
        case ("me", 0): self = .me
        case (_, 0):
            guard let section = AppSection(rawValue: host) else { throw .malformed }
            self = .section(section)
        default: throw .malformed
        }
    }

    public var url: URL {
        switch self {
        case .section(let section): Self.link(section.rawValue)
        case .me: Self.link("me")
        case .game(let title): Self.link("game", title.rawValue)
        case .downloads: Self.link("downloads")
        case .buildHosts: Self.link("build-hosts")
        case .addFriend(let code): code.map { Self.link("add-friend", $0.description) } ?? Self.link("add-friend")
        case .addBuildHost(let code): code.map { Self.link("add-build-host", $0.description) } ?? Self.link("add-build-host")
        case .newMoment: Self.link("new-moment")
        case .bell: Self.link("bell")
        case .devices: Self.link("devices")
        case .moment(let moment): Self.link("moment", moment.description)
        case .play(let title): Self.link("play", title.rawValue)
        case .join(let pass): (try? pass.link()) ?? Self.link("join")
        case .friend(let person): Self.link("friend", person.rawValue)
        case .chat(let person): Self.link("chat", person.rawValue)
        case .groupChat(let group): Self.link("group-chat", group.rawValue)
        case .room(let room): Self.link("room", room.rawValue)
        }
    }

    public var needsOnlineIdentity: Bool {
        switch self {
        case .buildHosts, .addFriend, .addBuildHost, .newMoment, .bell, .devices, .moment, .join, .friend, .chat, .groupChat, .room: true
        case .section, .me, .game, .downloads, .play: false
        }
    }

    public var actsAtOnce: Bool {
        switch self {
        case .play, .join: true
        case .section, .me, .game, .downloads, .buildHosts, .addFriend, .addBuildHost, .newMoment, .bell, .devices, .moment, .friend, .chat, .groupChat, .room: false
        }
    }

    public var friendCode: FriendCode? {
        switch self {
        case .addFriend(let code), .addBuildHost(let code): code
        case .section, .me, .game, .downloads, .buildHosts, .newMoment, .bell, .devices, .moment, .play, .join, .friend, .chat, .groupChat, .room: nil
        }
    }

    private static func friendCode(_ text: String) throws(Reason) -> FriendCode {
        guard let code = FriendCode(text) else { throw .malformed }
        return code
    }

    private static func link(_ host: String, _ path: String...) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.path = path.map { "/" + $0 }.joined()
        return components.url!
    }
}
