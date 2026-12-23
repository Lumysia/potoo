import BurrowCore
import PotooInterface

extension PotooInterface.Identifier where Tag == PersonTag {
    public init(_ person: PersonID) { self.init(rawValue: person.description) }
}

extension PotooInterface.Identifier where Tag == DeviceTag {
    public init(_ device: DeviceID) { self.init(rawValue: device.description) }
}

extension PotooInterface.Identifier where Tag == RoomTag {
    public init(_ room: RoomID) { self.init(rawValue: room.description) }
}

extension PotooInterface.Identifier where Tag == GroupTag {
    public init(_ group: GroupID) { self.init(rawValue: group.description) }
}

extension PersonID {
    public init?(_ person: PersonRef) { self.init(person.rawValue) }
}

extension DeviceID {
    public init?(_ device: DeviceRef) { self.init(device.rawValue) }
}

extension GroupID {
    public init?(_ group: GroupRef) { self.init(group.rawValue) }
}
