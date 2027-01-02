import Foundation

/// What the player brought from their own console, as settings shows it.
public struct SystemFilesState: Hashable, Sendable {
    /// Whether the console's keys are on this device.
    public var hasKeys: Bool
    /// Whether system data is on this device.
    public var hasSystemData: Bool
    /// The system version the data came from, such as "22.1.0", when the data says.
    public var systemVersion: String?

    public init(hasKeys: Bool = false, hasSystemData: Bool = false, systemVersion: String? = nil) {
        self.hasKeys = hasKeys
        self.hasSystemData = hasSystemData
        self.systemVersion = systemVersion
    }
}

/// The files of a player's own console that an engine's games read: its keys, and the data of
/// its system software (Mii parts, for one). They stay on the device they were imported on and
/// are never sent anywhere.
public protocol SystemFiles: Sendable {
    func state() async -> SystemFilesState
    /// Keeps a copy of the console's keys file, or of the one in a `.zip`. `notConsoleKeys` when there is none.
    func importKeys(from file: URL) async throws(Reason)
    func removeKeys() async throws(Reason)
    /// Reads system data out of a folder or `.zip` holding the console's system software, replacing what
    /// was imported before only once the new data is complete. `consoleKeysNeeded` without keys,
    /// `consoleKeysTooOld` when the software is newer than the keys, `notSystemSoftware` when the
    /// source holds none these keys open, `archiveUnreadable` when it is another kind of file and `archiveDamaged` when it is a broken `.zip`.
    func importSystemData(from source: URL) async throws(Reason)
    func removeSystemData() async throws(Reason)
}
