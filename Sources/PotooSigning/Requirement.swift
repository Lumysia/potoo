import Foundation

/// The rule the system knows signed code by across versions: its identifier and who signed it.
enum Requirement {
    private static let identifier: UInt32 = 2
    private static let and: UInt32 = 6
    private static let certificateField: UInt32 = 11
    private static let certificateExtension: UInt32 = 14
    private static let appleAnchor: UInt32 = 15
    private static let exists: UInt32 = 0
    private static let equals: UInt32 = 1
    private static let designated: UInt32 = 3
    private static let developerIntermediate = Data([0x2A, 0x86, 0x48, 0x86, 0xF7, 0x63, 0x64, 0x06, 0x02, 0x01])

    static let none = Blob.requirements.wrap(Data(count: 4))

    static func designated(identifier name: String, signer: String) -> Data {
        var rule = BigEndianWriter()
        rule.put(UInt32(1))
        rule.put(and)
        rule.put(identifier)
        text(Data(name.utf8), in: &rule)
        rule.put(and)
        rule.put(appleAnchor)
        rule.put(and)
        rule.put(certificateField)
        rule.put(UInt32(0))
        text(Data("subject.CN".utf8), in: &rule)
        rule.put(equals)
        text(Data(signer.utf8), in: &rule)
        rule.put(certificateExtension)
        rule.put(UInt32(1))
        text(developerIntermediate, in: &rule)
        rule.put(exists)
        var set = BigEndianWriter()
        set.put(UInt32(1))
        set.put(designated)
        set.put(UInt32(20))
        set.put(Blob.requirement.wrap(rule.bytes))
        return Blob.requirements.wrap(set.bytes)
    }

    private static func text(_ bytes: Data, in writer: inout BigEndianWriter) {
        writer.put(UInt32(bytes.count))
        writer.put(bytes)
        writer.pad(to: 4)
    }
}
