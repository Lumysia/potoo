import Foundation

/// Where the engines of this copy of the app keep things, and what they reach of the app's.
public struct EnginePlace: Sendable {
    /// The app's own folder. Every engine keeps to a folder of its own inside.
    public var root: URL
    public var caches: URL
    /// Where screenshots go as files; nil where they go to the photo library.
    public var screenshots: URL?
    public var history: any SaveHistoryWriter
    public var files: any SharedFiles

    public init(root: URL, caches: URL, screenshots: URL?, history: any SaveHistoryWriter, files: any SharedFiles) {
        self.root = root
        self.caches = caches
        self.screenshots = screenshots
        self.history = history
        self.files = files
    }
}

/// The engines built into this copy of the app, with what their platforms bring along. Which ones
/// those are follows from what each engine declares in `Package.swift`, so nothing past this type
/// knows an engine by name. What is nil or empty here has no place in the app.
public struct EngineSet: Sendable {
    /// The first one is asked about a game that has no build yet.
    public var engines: [EngineDescriptor]
    public var platforms: [GamePlatform]
    public var roomServers: [any RoomServer]
    /// How each platform's mods lie in a folder; a platform without one takes no mods.
    public var mods: ByPlatform<any ModLayout>
    /// Those of them that take games from files on this device.
    public var preparers: [any GamePreparer]
    /// Whether one of them gets its games from a build host.
    public var usesBuildHosts = false
    /// Whether one of them runs code that comes with a game rather than with the app.
    public var takesDownloadedCode = false
    public var systemFiles: (any SystemFiles)?
    public var gameSigning: (any GameSigning)?
    public var cheats: (any CheatLibrary)?
    public var amiibo: (any AmiiboLibrary)?
    /// What they need of the system beyond what Potoo itself asks for.
    public var permissions: [Permission] = []

    public init(
        engines: [EngineDescriptor] = [], preparers: [any GamePreparer] = [], platforms: [GamePlatform] = [], roomServers: [any RoomServer] = [], mods: ByPlatform<any ModLayout> = ByPlatform([]),
        systemFiles: (any SystemFiles)? = nil, gameSigning: (any GameSigning)? = nil, cheats: (any CheatLibrary)? = nil, amiibo: (any AmiiboLibrary)? = nil
    ) {
        self.engines = engines
        self.preparers = preparers
        self.platforms = platforms
        self.roomServers = roomServers
        self.mods = mods
        self.systemFiles = systemFiles
        self.gameSigning = gameSigning
        self.cheats = cheats
        self.amiibo = amiibo
    }
}
