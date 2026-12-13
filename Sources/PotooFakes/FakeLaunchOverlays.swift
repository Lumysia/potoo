import PotooInterface

/// Launch overlays fixed in advance; empty by default, for modules that need overlays before
/// the workshop exists.
public struct FakeLaunchOverlays: LaunchOverlays {
    public var overlays: [LaunchOverlay]

    public init(_ overlays: [LaunchOverlay] = []) {
        self.overlays = overlays
    }

    public func overlays(for title: TitleID, build: GameBuildID) async throws(Reason) -> [LaunchOverlay] {
        overlays
    }
}
