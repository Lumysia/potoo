import PotooAssembly
import PotooEnginesOpen
import PotooSigning

/// What this copy of the app is made of: every engine, and the pages they need.
enum Flavour {
    static let engines: Assembly.LinkedEngines = linkedEngines
    static let hasICloud = AppSignature.running.hasICloud
    static let features: [AppFeature] = [.buildHosts, .gameSigning, .console]
}
