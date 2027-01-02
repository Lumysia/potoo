import BurrowCore
import Foundation
import Observation
import PotooBurrow
import PotooInterface

@Observable
public final class GameDetailModel {
    public struct Source: Hashable, Sendable {
        public enum Release: Hashable, Sendable {
            case original
            case version(HostGame.Version)
        }

        public var release: Release?
        public var addOns: [String]

        public init(_ contents: BuildContents) {
            release = contents.version.map(Release.version) ?? (contents.update == nil ? .original : nil)
            addOns = contents.addOns.map { $0.name.resolved() }
        }
    }

    public let title: TitleID
    public private(set) var game: Game?
    public private(set) var source: Source?
    public private(set) var offer: GameOffer?
    public private(set) var download: Int64?
    public private(set) var playTime = Duration.zero
    public private(set) var weeksPlayed: [PlayedPeriod] = []
    public private(set) var daysPlayed: [PlayedPeriod] = []
    public private(set) var playsTogether = false
    public private(set) var friendRooms: [FriendRoomEntry] = []
    public private(set) var isLoaded = false
    public let scores: ScoresModel
    public let saves: SavesModel
    public let mods: ModsModel
    public var failure: Reason?

    private var deviceDetails: [Device.ID: DeviceDetails] = [:]
    private let services: AppServices

    public init(title: TitleID, services: AppServices) {
        self.title = title
        self.services = services
        scores = ScoresModel(title: title, services: services)
        saves = SavesModel(title: title, services: services)
        mods = ModsModel(title: title, services: services)
    }

    public var playedDevices: PlayedDevices {
        guard let burrow = services.burrow.ready else {
            return PlayedDevices([], details: [:], this: services.system.device.device.id)
        }
        return PlayedDevices(burrow.identity.devices.all, details: deviceDetails, this: services.system.device.device.id)
    }

    public var canUpdate: Bool {
        game?.hasUpdate == true && !canRetry
    }

    public var canRetry: Bool {
        if case .failed = game?.install.preparation { true } else { false }
    }

    public func follow() async {
        let library = services.library.changes()
        let installer = services.installer.changes()
        let sessions = services.sessions.changes()
        let client = services.buildClient.changes()
        let covers = services.covers.changes()
        let rooms = services.rooms.changes()
        await reload()
        await withTaskGroup { group in
            group.addTask {
                for await change in library {
                    if change == .items || change == .choice(self.title) { await self.reload() }
                }
            }
            group.addTask {
                for await title in installer where title == self.title { await self.reload() }
            }
            group.addTask {
                for await change in sessions {
                    if case .ended(let record) = change, record.title == self.title { await self.reload() }
                }
            }
            group.addTask { await self.scores.follow() }
            group.addTask { await self.saves.follow() }
            group.addTask { await self.mods.follow() }
            group.addTask { await self.followDevices() }
            group.addTask { for await change in client where change != .status { await self.reload() } }
            group.addTask { for await _ in covers { await self.reload() } }
            group.addTask { for await change in rooms where change == .friendRooms { await self.reloadFriendRooms() } }
        }
    }

    private func followDevices() async {
        let wasOpen = services.burrow.ready != nil
        guard let burrow = await services.burrow.settled() else { return }
        if !wasOpen { await reload() }
        let kind = PerDeviceRecords<DeviceDetails>(DeviceDetails.self)
        let changes = burrow.data.changes(in: kind)
        deviceDetails = (try? await burrow.data.values(in: kind)) ?? [:]
        for await details in changes { deviceDetails = details }
    }

    public var isInLibrary: Bool { game != nil && offer == nil }

    public var isOnDevice: Bool { isInLibrary && game?.isInstalled == true }

    public func reload() async {
        let item = await services.library.item(title)
        let offer = item == nil ? await services.offers { $0 == self.title }.first : nil
        guard item != nil || offer != nil else {
            game = nil
            self.offer = nil
            isLoaded = true
            return
        }
        let records: [PlayRecord]
        switch await outcome({ () async throws(Reason) in try await self.services.sessions.records(of: self.title) }) {
        case .success(let read): records = read
        case .failure(let reason):
            failure = reason
            isLoaded = true
            return
        }
        if let item {
            game = Game(
                item: item, install: await services.installer.state(of: title), records: records,
                cover: await services.covers.cover(of: item), banner: await services.covers.banner(of: item)
            )
            source = await source(of: item)
            download = nil
        } else if let offer {
            game = Game(offer: offer, records: records, banner: await services.covers.banner(of: offer.game, from: offer.host.id))
            let plan = offer.sources[0].plan
            source = Source(BuildContents(of: plan.choice(), in: offer.game))
            download = await services.buildClient.catalog(of: offer.host.id)?.download(of: plan.choice(), on: services.system.device.device, with: services.engines)
        }
        self.offer = offer
        playTime = records.playTime
        weeksPlayed = Self.shown(records, by: .weekOfYear)
        daysPlayed = Self.shown(records, by: .day)
        await reloadFriendRooms()
        isLoaded = true
    }

    public func get(_ plan: InstallPlan) async -> Reason? {
        let failure = await attempt { try await self.services.get(plan) }
        await reload()
        return failure
    }

    public func install() async {
        failure = await attempt { try await self.services.installer.prepare(self.title, on: nil) }
    }

    private static func shown(_ records: [PlayRecord], by period: Calendar.Component) -> [PlayedPeriod] {
        records.playTime(by: period, in: .current).filter { $0.played >= .seconds(60) }
    }

    private func source(of item: LibraryItem) async -> Source? {
        if let contents = game?.install.current?.contents {
            return Source(contents)
        }
        guard let choice = item.choice, let game = await services.offer(of: choice, title: title) else { return nil }
        return Source(BuildContents(of: choice, in: game))
    }

    private func reloadFriendRooms() async {
        if game?.install.launch.isAvailable == true, case .choose(let options) = await services.sessions.play(title) {
            playsTogether = true
            friendRooms = options.together.isAvailable ? await services.friendRoomEntries(for: title) : []
        } else {
            playsTogether = false
            friendRooms = game?.isInstalled == false ? await services.friendRoomEntries(for: title) : []
        }
    }
}
