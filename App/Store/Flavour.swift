import PotooAssembly
import PotooEnginesStore

/// What the App Store copy is made of: the engines that can be inside it and need no pages of
/// their own, signed with what `Config/Store.entitlements` lists.
enum Flavour {
    static let engines: Assembly.LinkedEngines = linkedEngines
    static let hasICloud = true
    static let features: [AppFeature] = []
}
