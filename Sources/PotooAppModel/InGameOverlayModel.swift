import Foundation
import Observation
import PotooInterface

/// The overlay over a running game: what the player can do without leaving it.
@Observable
public final class InGameOverlayModel: Identifiable {
    public let session: ActiveSession
    public let gameName: String
    /// The settings the game takes at once, drawn as on its settings page; nil when it takes none.
    public let adjustments: SettingsModel?
    public var failure: Reason?
    /// The pages open over the menu, the last one in front.
    public var path: [Page] = []

    public enum Page: Hashable, Sendable {
        case room(RoomID)
        case adjustments
    }

    private let services: AppServices

    public var id: SessionID { session.id }
    public var offersScreenshot: Bool { session.capabilities.contains(.screenshots) }
    public var offersAmiibo: Bool { session.capabilities.contains(.amiibo) }

    init(session: ActiveSession, gameName: String, live: Set<SettingID>, services: AppServices) {
        self.session = session
        self.gameName = gameName
        self.services = services
        adjustments = live.isEmpty ? nil : SettingsModel(title: session.title, live: live, services: services)
    }

    func takeScreenshot() async -> Bool {
        failure = await attempt { try await self.services.sessions.takeScreenshot() }
        return failure == nil
    }

    func scanAmiibo(_ file: URL) async -> Bool {
        failure = await attempt { try await self.services.sessions.scanAmiibo(file) }
        return failure == nil
    }

    public func quit() async {
        await services.sessions.stop()
    }
}
