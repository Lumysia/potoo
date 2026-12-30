import Foundation

/// The engine inside an app that brings it, rather than with each game.
package struct CarriedPSPEngine: Sendable {
    package let framework: URL
    package let version: String

    /// Nil for an app without one.
    package init?(in app: Bundle) {
        guard let framework = app.privateFrameworksURL?.appendingPathComponent("PPSSPP.framework", isDirectory: true), let bundle = Bundle(url: framework) else { return nil }
        self.framework = framework
        version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }
}
