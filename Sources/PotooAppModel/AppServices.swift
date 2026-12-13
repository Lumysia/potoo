import PotooInterface
import enum BurrowCore.Opened

public enum AppFeature: Hashable, Sendable, CaseIterable {
    case online
    case buildHosts
    case rooms
    case workshop
}

public struct AppServices: Sendable {
    public var library: any GameLibrary
    public var installer: any Installer
    public var buildClient: any BuildServiceClient
    public var sessions: any PlaySessions
    public var saves: any Saves
    public var rooms: any Rooms
    public var workshop: any Workshop
    public var workshopKinds: Registry<WorkshopKind>
    public var settings: any SettingsStore
    public var media: any Media
    public var system: SystemServices
    public var burrow: Opened?
    public var unavailable: Set<AppFeature>

    public init(
        library: any GameLibrary,
        installer: any Installer,
        buildClient: any BuildServiceClient,
        sessions: any PlaySessions,
        saves: any Saves,
        rooms: any Rooms,
        workshop: any Workshop,
        workshopKinds: Registry<WorkshopKind>,
        settings: any SettingsStore,
        media: any Media,
        system: SystemServices,
        burrow: Opened?,
        unavailable: Set<AppFeature> = []
    ) {
        self.library = library
        self.installer = installer
        self.buildClient = buildClient
        self.sessions = sessions
        self.saves = saves
        self.rooms = rooms
        self.workshop = workshop
        self.workshopKinds = workshopKinds
        self.settings = settings
        self.media = media
        self.system = system
        self.burrow = burrow
        self.unavailable = burrow == nil ? unavailable.union([.online]) : unavailable
    }

    public func isAvailable(_ feature: AppFeature) -> Bool {
        !unavailable.contains(feature)
    }
}
