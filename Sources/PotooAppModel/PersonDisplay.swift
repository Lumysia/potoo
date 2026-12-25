import BurrowCore

extension PersonName {
    public var ofOther: String? {
        switch self {
        case .me: nil
        case .friend(let name), .known(let name): name
        case .stranger(let shortCode): shortCode
        }
    }
}

extension Person {
    public var sharedPresence: Presence? { relation == .friend ? presence : nil }
}
