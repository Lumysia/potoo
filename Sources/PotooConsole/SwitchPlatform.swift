import PotooInterface

extension GamePlatform {
    public static let nintendoSwitch = GamePlatform.unprefixed(id: "switch", name: "Nintendo Switch", isCode: { $0.count == 16 && $0.allSatisfy(\.isHexDigit) }, art: SwitchShops.fetch)
}
