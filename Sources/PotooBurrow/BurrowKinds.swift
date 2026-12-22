import BurrowCore
import Foundation
import PotooInterface

extension KindDescriptor {
    /// The Burrow descriptor for one of the app's data kinds; startup registers every kind in
    /// `DataKinds.registry` through this, so both sides always agree.
    public init(_ descriptor: DataKindDescriptor) {
        self.init(
            name: KindName(descriptor.name),
            category: Category(descriptor.category, version: descriptor.version),
            maximumBytes: descriptor.maximumBytes,
            retention: BurrowCore.Retention(descriptor.retention)
        )
    }
}

extension KindDescriptor.Category {
    init(_ category: DataCategory, version: UInt32) {
        switch category {
        case .record(let rule, let readers): self = .record(BurrowCore.MergeRule(rule), BurrowCore.Readers(readers))
        case .message(let reader): self = .message(version: version, reader: BurrowCore.MessageReader(reader))
        case .status(let readers, let expiry): self = .status(BurrowCore.Readers(readers), expiry: expiry)
        }
    }
}

extension BurrowCore.MergeRule {
    init(_ rule: PotooInterface.MergeRule) {
        self.init(rawValue: rule.rawValue)!
    }
}

extension BurrowCore.Readers {
    init(_ readers: PotooInterface.Readers) {
        self.init(rawValue: readers.rawValue)!
    }
}

extension BurrowCore.MessageReader {
    init(_ reader: PotooInterface.MessageReader) {
        switch reader {
        case .person: self = .person
        case .app: self = .app
        }
    }
}

extension BurrowCore.Retention {
    init(_ retention: PotooInterface.Retention) {
        switch retention {
        case .forever: self = .forever
        case .days(let days): self = .days(days)
        }
    }
}

extension RecordKind {
    fileprivate static func burrowName(expecting rule: PotooInterface.MergeRule) -> KindName {
        guard case .record(rule, _) = descriptor.category else {
            preconditionFailure("\(descriptor.name) is not a \(rule.rawValue) record kind")
        }
        return KindName(descriptor.name)
    }

    fileprivate static var burrowReaders: BurrowCore.Readers {
        guard case .record(_, let readers) = descriptor.category else { preconditionFailure("\(descriptor.name) is not a record kind") }
        return BurrowCore.Readers(readers)
    }
}

extension LatestRecords where Key == String, Value: RecordKind {
    /// The Burrow kind holding the latest value of `Value` under each record key.
    public init(_ kind: Value.Type) {
        self.init(kind.burrowName(expecting: .latestPerKey), readers: kind.burrowReaders, maximumBytes: kind.descriptor.maximumBytes, retention: BurrowCore.Retention(kind.descriptor.retention))
    }
}

extension RecordSet where Element: RecordKind {
    public init(_ kind: Element.Type) {
        self.init(kind.burrowName(expecting: .addRemoveSet), readers: kind.burrowReaders, maximumBytes: kind.descriptor.maximumBytes, retention: BurrowCore.Retention(kind.descriptor.retention))
    }
}

extension GrowingSet where Element: RecordKind {
    public init(_ kind: Element.Type) {
        self.init(kind.burrowName(expecting: .growOnlySet), readers: kind.burrowReaders, maximumBytes: kind.descriptor.maximumBytes, retention: BurrowCore.Retention(kind.descriptor.retention))
    }
}

extension PerDeviceRecords where Value: RecordKind {
    public init(_ kind: Value.Type) {
        self.init(kind.burrowName(expecting: .perDevice), readers: kind.burrowReaders, maximumBytes: kind.descriptor.maximumBytes, retention: BurrowCore.Retention(kind.descriptor.retention))
    }
}

extension StatusKind where Value: PotooInterface.DataKind {
    /// The Burrow kind for one of the app's short-lived statuses.
    public init(_ kind: Value.Type) {
        guard case .status(let readers, let expiry) = kind.descriptor.category else {
            preconditionFailure("\(kind.descriptor.name) is not a status kind")
        }
        self.init(KindName(kind.descriptor.name), readers: BurrowCore.Readers(readers), expiry: expiry, maximumBytes: kind.descriptor.maximumBytes)
    }
}

struct RegisteredKind: BurrowCore.DataKind {
    let descriptor: KindDescriptor
}

extension AppData {
    /// Registers the app's data kinds with Burrow, one to one.
    public func register(_ kinds: [any PotooInterface.DataKind.Type]) async throws(BurrowError) {
        try await register(kinds.map { RegisteredKind(descriptor: KindDescriptor($0.descriptor)) })
    }
}
