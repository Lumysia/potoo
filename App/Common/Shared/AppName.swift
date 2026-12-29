import Foundation

extension Bundle {
    /// What the system calls the app.
    var displayName: String {
        object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Potoo"
    }
}
