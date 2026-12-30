import Foundation
import PotooInterface

enum RoomAddresses {
    static let network = LANAddress(10, 13, 0, 0)
    static let prefixLength = 16
    static let server = LANAddress(10, 13, 255, 252)
    static let natCheck = [LANAddress(10, 13, 255, 253), LANAddress(10, 13, 255, 254)]
    static let highestSeat = 0xFF00

    static func address(of seat: Int) -> LANAddress {
        LANAddress(network.value | UInt32(seat))
    }

    static func seat(of address: LANAddress) -> Int? {
        let host = Int(address.value & 0xFFFF)
        return address.value & 0xFFFF_0000 == network.value && host > 0 && host <= highestSeat ? host : nil
    }

    static func plan(seat: Int, server serving: Bool) -> LANPlan {
        LANPlan(address: address(of: seat), prefixLength: prefixLength, server: serving ? server : nil, natCheck: natCheck)
    }
}

enum RoomNotice: Codable, Equatable {
    case request(account: String, name: String, userSlot: Int, compatibility: RoomCompatibility)
    case seated(Int)
    case refused(Reason)
    case table(SeatTable, services: Set<OnlineService>, capacity: Int)
    case heard(seat: Int, from: [Int: Int], matched: Set<Int>)
    case records([KeptRecord])
    case ownScoresOnly(Bool)
    case friends(Set<String>)
    case kept(KeptRecord)
    case say(UUID, RoomLine.Body)
    case said(SaidLine)
    case connected(Bool)
    case playing(Set<Int>)
    case talks(Bool)
    case talkers(Set<Int>)
}

enum RoomFrame: Equatable {
    case notice(RoomNotice)
    case open(stream: UInt32, to: LANEndpoint, fromPort: UInt16)
    case data(stream: UInt32, fromOpener: Bool, Data)
    case finish(stream: UInt32, fromOpener: Bool)
    case close(stream: UInt32, fromOpener: Bool)

    private enum Tag: UInt8 {
        case notice = 0, open, data, finish, close
    }

    var bytes: Data {
        get throws(Reason) {
            var out = Data()
            switch self {
            case .notice(let notice):
                out.append(Tag.notice.rawValue)
                out.append(try Wire.encode(notice))
            case .open(let stream, let to, let fromPort):
                out.append(Tag.open.rawValue)
                out.appendBig(stream)
                out.appendBig(to.address.value)
                out.appendBig(to.port)
                out.appendBig(fromPort)
            case .data(let stream, let fromOpener, let bytes):
                out.append(Tag.data.rawValue | (fromOpener ? 0x80 : 0))
                out.appendBig(stream)
                out.append(bytes)
            case .finish(let stream, let fromOpener):
                out.append(Tag.finish.rawValue | (fromOpener ? 0x80 : 0))
                out.appendBig(stream)
            case .close(let stream, let fromOpener):
                out.append(Tag.close.rawValue | (fromOpener ? 0x80 : 0))
                out.appendBig(stream)
            }
            return out
        }
    }

    init?(_ bytes: Data) {
        let bytes = Data(bytes)
        guard let first = bytes.first, let tag = Tag(rawValue: first & 0x7F) else { return nil }
        let fromOpener = first & 0x80 != 0
        let body = bytes.dropFirst()
        if tag == .notice {
            guard let notice = try? Wire.decode(RoomNotice.self, from: Data(body)) else { return nil }
            self = .notice(notice)
            return
        }
        guard let stream = body.big(UInt32.self, at: 0) else { return nil }
        switch tag {
        case .notice:
            return nil
        case .open:
            guard let address = body.big(UInt32.self, at: 4), let port = body.big(UInt16.self, at: 8), let fromPort = body.big(UInt16.self, at: 10) else { return nil }
            self = .open(stream: stream, to: LANEndpoint(LANAddress(address), port), fromPort: fromPort)
        case .data:
            self = .data(stream: stream, fromOpener: fromOpener, Data(body.dropFirst(4)))
        case .finish:
            self = .finish(stream: stream, fromOpener: fromOpener)
        case .close:
            self = .close(stream: stream, fromOpener: fromOpener)
        }
    }
}

struct RoomDatagram: Equatable {
    var toPort: UInt16
    var fromPort: UInt16
    var broadcast: Bool
    var payload: Data

    var bytes: Data {
        var out = Data()
        out.appendBig(toPort)
        out.appendBig(fromPort)
        out.append(broadcast ? 1 : 0)
        out.append(payload)
        return out
    }

    init(toPort: UInt16, fromPort: UInt16, broadcast: Bool, payload: Data) {
        self.toPort = toPort
        self.fromPort = fromPort
        self.broadcast = broadcast
        self.payload = payload
    }

    init?(_ bytes: Data) {
        let bytes = Data(bytes)
        guard let toPort = bytes.big(UInt16.self, at: 0), let fromPort = bytes.big(UInt16.self, at: 2), bytes.count >= 5 else { return nil }
        self.init(toPort: toPort, fromPort: fromPort, broadcast: bytes[bytes.startIndex + 4] != 0, payload: Data(bytes.dropFirst(5)))
    }
}

extension Data {
    mutating func appendBig<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }

    func big<T: FixedWidthInteger>(_ type: T.Type, at offset: Int) -> T? {
        let size = MemoryLayout<T>.size
        guard offset >= 0, count >= offset + size else { return nil }
        return self[(startIndex + offset)..<(startIndex + offset + size)].reduce(T(0)) { $0 << 8 | T($1) }
    }
}
