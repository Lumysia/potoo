import PotooInterface

extension S2ArmConfig {
    /// The versions Potoo was tried with, oldest first.
    public static let versions = [EngineVersion(name: "v0.8.5", commit: "56915d99c9c4374d8c73edb711cae1ea65eeb73b")]

    public static func recipe(keys: String) -> S2ArmConfig {
        S2ArmConfig(keys: keys, releases: ["56915d99c9c4374d8c73edb711cae1ea65eeb73b": Release(
            url: "https://github.com/jhaizhou-ops/S2Arm/releases/download/v0.8.5/S2Arm-mac-arm64.dmg",
            sha256: "sha256:9122803a5a97d8433f5a97d1321f56946d34f966a789ba5ed05432c890dd1892"
        )])
    }
}
