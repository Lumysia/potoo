import Foundation

struct BigEndianWriter {
    private(set) var bytes = Data()

    mutating func put(_ value: UInt32) {
        withUnsafeBytes(of: value.bigEndian) { bytes.append(contentsOf: $0) }
    }

    mutating func put(_ value: UInt64) {
        withUnsafeBytes(of: value.bigEndian) { bytes.append(contentsOf: $0) }
    }

    mutating func put(_ value: UInt8) {
        bytes.append(value)
    }

    mutating func put(_ value: Data) {
        bytes.append(value)
    }

    mutating func pad(to alignment: Int) {
        while !bytes.count.isMultiple(of: alignment) { bytes.append(0) }
    }
}

extension Data {
    func number<Number: FixedWidthInteger>(_ type: Number.Type, at offset: Int) -> Number? {
        let size = MemoryLayout<Number>.size
        guard offset >= 0, offset <= count - size else { return nil }
        return withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: type) }
    }

    func bigEndian(at offset: Int) -> UInt32? {
        number(UInt32.self, at: offset).map(UInt32.init(bigEndian:))
    }

    func part(_ offset: Int, _ length: Int) -> Data? {
        guard offset >= 0, length >= 0, offset <= count, length <= count - offset else { return nil }
        return Data(dropFirst(offset).prefix(length))
    }

    mutating func set<Number: FixedWidthInteger>(_ value: Number, at offset: Int) {
        Swift.withUnsafeBytes(of: value) { replaceSubrange((startIndex + offset)..<(startIndex + offset + $0.count), with: $0) }
    }
}
