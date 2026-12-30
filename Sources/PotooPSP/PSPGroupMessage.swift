import Foundation
import PotooInterface

/// The address of a PSP's network card, by which games know each other's players.
public struct PSPNetworkAddress: Hashable, Sendable, CustomStringConvertible {
    let bytes: Data

    init(_ bytes: Data) {
        self.bytes = Data(bytes)
    }

    /// Each seat of a room has its own, so two consoles in it never share one.
    public init(of address: LANAddress) {
        bytes = Data([0x02, 0x00]) + address.inOrder
    }

    static func random() -> PSPNetworkAddress {
        PSPNetworkAddress(Data([UInt8.random(in: 0...0xFF) & 0xFC | 0x02] + (0..<5).map { _ in UInt8.random(in: 0...0xFF) }))
    }

    public var description: String { bytes.map { String(format: "%02x", $0) }.joined(separator: ":") }
}

/// What a game says to the ad hoc server, and what it hears from it.
enum PSPGroupMessage: Equatable {
    struct Login: Equatable {
        var console: PSPNetworkAddress
        var name: Data
        var game: Data
    }

    case ping
    case login(Login)
    case connect(Data)
    case disconnect
    case scan
    case chat(Data)

    private static let addressSize = 6, nameSize = 128, gameSize = 9, groupSize = 8, chatSize = 64

    /// The whole message's, from its first byte; nil for one that doesn't exist.
    static func length(of message: Data) -> Int? {
        switch message.first {
        case 0, 3, 4: 1
        case 1: 1 + addressSize + nameSize + gameSize
        case 2: 1 + groupSize
        case 7: 1 + chatSize
        default: nil
        }
    }

    /// Nil when it says something no game may.
    init?(_ message: Data) {
        let body = Data(message.dropFirst())
        switch message.first {
        case 0:
            self = .ping
        case 1:
            let name = Data(body.dropFirst(Self.addressSize).prefix(Self.nameSize)), game = Data(body.suffix(Self.gameSize))
            guard name.first != 0, game.allSatisfy({ Self.isDigit($0) || Self.isCapital($0) }) else { return nil }
            self = .login(Login(console: PSPNetworkAddress(body.prefix(Self.addressSize)), name: name.dropLast() + [0], game: game))
        case 2:
            let name = body.prefix { $0 != 0 }
            guard name.allSatisfy({ Self.isDigit($0) || Self.isCapital($0 & ~0x20) }) else { return nil }
            self = .connect(name + Data(count: Self.groupSize - name.count))
        case 3:
            self = .disconnect
        case 4:
            self = .scan
        case 7:
            self = .chat(body.dropLast() + [0])
        default:
            return nil
        }
    }

    private static func isDigit(_ byte: UInt8) -> Bool { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) }
    private static func isCapital(_ byte: UInt8) -> Bool { (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte) }

    static func joined(_ player: Login, at address: LANAddress) -> Data { Data([2]) + player.name + player.console.bytes + address.inOrder }
    static func left(_ address: LANAddress) -> Data { Data([3]) + address.inOrder }
    static func found(_ group: Data, _ bssid: PSPNetworkAddress) -> Data { Data([4]) + group + bssid.bytes }
    static let scanned = Data([5])
    static func connected(to bssid: PSPNetworkAddress) -> Data { Data([6]) + bssid.bytes }
    static func said(_ text: Data, by player: Login) -> Data { Data([7]) + text + player.name }
}

extension LANAddress {
    fileprivate var inOrder: Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }
}
