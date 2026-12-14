#if canImport(RoomServerKit)
import Foundation
import PotooInterface
import RoomServerKit

/// What every member's device answers its own game: the NAT check at the room's two NAT check
/// addresses, and STUN and TURN at the first one, relayed to the other members.
struct RoomResponder: LANResponder {
    private let address: LANAddress
    private let natCheck: [LANAddress]
    private let relay: RoomRelay?

    init(_ lan: LANPlan) {
        address = lan.address
        natCheck = lan.natCheck
        relay = lan.natCheck.first.flatMap { RoomRelay(server: $0.value, own: lan.address.value) }
    }

    func fromGame(_ datagram: LANDatagram) -> [LANRoute]? {
        let to = datagram.to
        if natCheck.count == 2, natCheck.contains(to.address), RoomServerKit.RoomServer.natCheckPorts.contains(to.port) {
            let reply = RoomServerKit.RoomServer.natCheck(
                [UInt8](datagram.payload),
                from: (datagram.from.address.value, datagram.from.port),
                to: (to.address.value, to.port),
                servers: (natCheck[0].value, natCheck[1].value)
            )
            return reply.map { [.game(LANDatagram(from: LANEndpoint(LANAddress($0.address), $0.port), to: datagram.from, payload: Data($0.reply)))] } ?? []
        }
        guard let relay, to == LANEndpoint(natCheck[0], RoomRelay.port) else { return nil }
        return relay.fromEngine([UInt8](datagram.payload), clientPort: datagram.from.port).map { [route($0)] } ?? []
    }

    func fromRoom(_ datagram: LANDatagram) -> [LANRoute]? {
        relay?.fromRoom([UInt8](datagram.payload), from: datagram.from.address.value, fromPort: datagram.from.port, toPort: datagram.to.port).map { [route($0)] }
    }

    private func route(_ output: RoomRelay.Output) -> LANRoute {
        switch output {
        case .engine(let port, let from, let fromPort, let bytes):
            .game(LANDatagram(from: LANEndpoint(LANAddress(from), fromPort), to: LANEndpoint(address, port), payload: Data(bytes)))
        case .room(let to, let port, let fromPort, let bytes):
            .room(LANDatagram(from: LANEndpoint(address, fromPort), to: LANEndpoint(LANAddress(to), port), payload: Data(bytes)))
        }
    }
}
#endif
