import BurrowCore
import PotooInstall
import PotooInterface

/// The downloads of a device whoever plays on it. A player only lends their Burrow: when another
/// player comes, the Burrow of the one who left stays open until what they asked for is here.
actor DeviceDownloads {
    let clients: BuildClients
    let installer: GameInstaller
    private let turns = Turns<Everything>()
    private var closing: Task<Void, Never>?

    init(clients: BuildClients, installer: GameInstaller) {
        self.clients = clients
        self.installer = installer
    }

    func enter(_ player: PlayerID) async -> Burrow? {
        await turns.take(.everything) {
            let burrow = await clients.enter(player)
            if closing == nil {
                closing = Task { [weak self, ended = installer.workEnded] in
                    for await _ in ended { await self?.closeFinished() }
                }
                await installer.start()
            } else {
                await installer.resume()
            }
            return burrow
        }
    }

    /// An identity set up while its player was already leaving has nobody left to close it.
    func connect(_ burrow: Burrow, of player: PlayerID) async {
        await turns.take(.everything) {
            if await clients.connect(burrow, of: player) {
                await installer.connect(burrow.data)
            } else {
                await burrow.close()
            }
        }
    }

    func leave(_ player: PlayerID, keepingDownloads: Bool) async {
        await turns.take(.everything) {
            await installer.disconnect()
            let staying = await pause { keepingDownloads || $0 != .player(player) }
            await clients.leave(stayingOpen: staying.contains(.player(player)))
        }
    }

    /// Ends what a player who left still brings, so their identity can be forgotten.
    func end(_ player: PlayerID) async {
        await turns.take(.everything) {
            let others = await clients.playersStaying.subtracting([player])
            await pause { $0 != .player(player) }
            await clients.keepOpen(others)
            await installer.resume()
        }
    }

    func stop() async {
        await turns.take(.everything) {
            closing?.cancel()
            await installer.stop()
            await clients.keepOpen([])
        }
    }

    @discardableResult
    private func pause(unless stays: (BuildClients.Carrier) -> Bool) async -> Set<BuildClients.Carrier> {
        let staying = await clients.carriers(of: installer.requestsUnderWay()).filter { stays($0.value) }
        await installer.pause(except: Set(staying.keys))
        return Set(staying.values)
    }

    private func closeFinished() async {
        await turns.take(.everything) {
            let carriers = Set(await clients.carriers(of: installer.requestsUnderWay()).values)
            await clients.keepOpen(await clients.playersStaying.filter { carriers.contains(.player($0)) })
        }
    }
}
