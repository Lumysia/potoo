import Foundation

/// What the Potoo app on a Mac tells the build host running beside it: which folder to serve
/// and whose host it is. The app writes it when its build host switch is turned on.
public struct LocalHostSettings: Codable, Hashable, Sendable {
    public static let fileName = "build-host.json"

    /// The host's folder, holding nxnative.json, its sources, chunks and database.
    public var root: String
    /// An invite link from the person the host belongs to, which the host answers with its
    /// friend request.
    public var owner: String
    /// Which build of the app's host program the system was last told to run, so an updated
    /// app registers its new one.
    public var program: String?
    /// Whether the host compiles pipeline archives for the devices it builds for. Off unless the
    /// owner turns it on.
    public var pipelineArchives: Bool

    public init(root: String, owner: String, program: String?, pipelineArchives: Bool = false) {
        self.root = root
        self.owner = owner
        self.program = program
        self.pipelineArchives = pipelineArchives
    }

    /// The Potoo app's own folder on this Mac, where it keeps these settings.
    public static var appFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Potoo", isDirectory: true)
    }

    public static var file: URL { appFolder.appendingPathComponent(fileName) }
}

/// Who a running host is in Burrow, written into its folder so the owner's app on the same Mac
/// can recognise the host's friend request.
public struct HostCard: Codable, Hashable, Sendable {
    public static let fileName = "host-card.json"

    /// The host's Burrow person id.
    public var person: String
    /// The host's friend code, for people who add it by hand.
    public var friendCode: String
    /// The host's name as its friends see it.
    public var name: String

    public init(person: String, friendCode: String, name: String) {
        self.person = person
        self.friendCode = friendCode
        self.name = name
    }
}
