import Foundation
import PotooInterface

/// The engine inside an app that brings it, rather than with each game.
package struct CarriedPSPEngine: PSPSharedEngine {
    package let framework: URL
    package let version: String
    package let isSignedHere = false

    /// Nil for an app without one.
    package init?(in app: Bundle) {
        guard let framework = app.privateFrameworksURL?.appendingPathComponent("PPSSPP.framework", isDirectory: true), let bundle = Bundle(url: framework) else { return nil }
        self.framework = framework
        version = bundle.object(forInfoDictionaryKey: "PotooEngineVersion") as? String ?? ""
    }

    package func ready() async throws(Reason) -> URL { framework }
}
