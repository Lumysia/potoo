import Foundation
import Observation
import PotooBurrow
import PotooInterface
import struct BurrowCore.Device
import struct BurrowCore.PerDeviceRecords

@Observable
public final class GameDetailModel {
    public struct Source: Hashable, Sendable {
        public var version: HostGame.Version?
        public var addOns: [String]
    }

    public let title: TitleID
    public private(set) var game: Game?
    public private(set) var source: Source?
    public private(set) var playTime = Duration.zero
    /// The weeks and the days with at least a minute of play, latest first.
    public private(set) var weeksPlayed: [PlayedPeriod] = []
    public private(set) var daysPlayed: [PlayedPeriod] = []
    /// Whether this game can be played with others from this device, so the page offers it.
    public private(set) var playsTogether = false
    public private(set) var friendRooms: [FriendRoomEntry] = []
    public private(set) var isLoaded = false
    public let scores: ScoresModel
    public var failure: Reason?

    private var deviceDetails: [Device.ID: DeviceDetails] = [:]
    private let services: AppServices

    public init(title: TitleID, services: AppServices) {
        self.title = title
        self.services = services
        scores = ScoresModel(title: title, services: services)
    }

    /// Which device each part of the play record was played on.
    public var playedDevices: PlayedDevices {
        guard case .ready(let burrow) = services.burrow else {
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
            group.addTask { await self.followDevices() }
            group.addTask { for await change in client where change != .status { await self.reload() } }
            group.addTask { for await _ in covers { await self.reload() } }
            group.addTask { for await change in rooms where change == .friendRooms { await self.reloadFriendRooms() } }
        }
    }

    private func followDevices() async {
        guard case .ready(let burrow) = services.burrow else { return }
        let kind = PerDeviceRecords<DeviceDetails>(DeviceDetails.self)
        let changes = burrow.data.changes(in: kind)
        deviceDetails = (try? await burrow.data.values(in: kind)) ?? [:]
        for await details in changes { deviceDetails = details }
    }

    public func reload() async {
        guard let item = await services.library.item(title) else {
            game = nil
            isLoaded = true
            return
        }
        async let install = services.installer.state(of: title)
        let records: [PlayRecord]
        switch await outcome({ () async throws(Reason) in try await self.services.sessions.records(of: self.title) }) {
        case .success(let read): records = read
        case .failure(let reason):
            failure = reason
            isLoaded = true
            return
        }
        game = Game(
            item: item, install: await install, records: records,
            cover: await services.covers.cover(of: item), banner: await services.covers.banner(of: item)
        )
        playTime = records.playTime
        weeksPlayed = Self.shown(records, by: .weekOfYear)
        daysPlayed = Self.shown(records, by: .day)
        source = await source(of: item)
        await reloadFriendRooms()
        isLoaded = true
    }

    public func install() async {
        failure = await attempt { try await self.services.installer.prepare(self.title, on: nil) }
    }

    private static func shown(_ records: [PlayRecord], by period: Calendar.Component) -> [PlayedPeriod] {
        records.playTime(by: period, in: .current).filter { $0.played >= .seconds(60) }
    }

    private func source(of item: LibraryItem) async -> Source? {
        guard let choice = item.choice else { return nil }
        let game = await services.offer(of: choice, title: title)
        return Source(
            version: game?.versions.first { $0.update == choice.update },
            addOns: game?.dlc.filter { choice.dlc.contains($0.digest) }.map { $0.name.resolved() } ?? []
        )
    }

    private func reloadFriendRooms() async {
        guard game?.install.launch.isAvailable == true, case .choose(let options) = await services.sessions.play(title) else {
            playsTogether = false
            friendRooms = []
            return
        }
        playsTogether = true
        friendRooms = options.together.isAvailable ? await services.friendRoomEntries(for: title) : []
    }
}
