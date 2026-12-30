import PotooInterface

extension GamePlatform {
    /// A PC game's title is a name of its own, which the catalog of the engine that plays it gives.
    public static let pc = GamePlatform(id: "pc", name: "PC") { name in
        name.split(separator: "-", omittingEmptySubsequences: false).allSatisfy { word in
            !word.isEmpty && word.allSatisfy { $0.isASCII && ($0.isUppercase || $0.isNumber) }
        }
    }
}

extension PackageFormat {
    public static let pcInstaller = PackageFormat("pc-installer", endings: ["exe"])
}
