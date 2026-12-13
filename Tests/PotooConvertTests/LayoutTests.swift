import Testing
@testable import PotooConvert

@Test func layoutGuideNamesTheManifest() {
    #expect(SnapshotLayout.guide.contains("manifest.json"))
}
