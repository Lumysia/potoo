import PotooInterface

extension EngineTraits {
    public static let ppsspp = EngineTraits(
        engine: .ppsspp,
        name: "PPSSPP",
        targets: [.iPhone, .iPad, .mac].map { EngineTarget(device: $0, minimumOS: OSVersion(26)) },
        delivery: .sharedApp,
        buildsOn: [.macOS]
    )
}
