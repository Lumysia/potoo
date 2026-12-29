import Foundation

/// What Potoo is called on every system: the identifier it is built with, which its helper
/// programs' identifiers and its data folder start from. A copy that a sideloading app renamed
/// keeps this data folder.
public enum AppBundle {
    public static let identifier = "io.github.potoo-app.potoo"
    /// The data folder inside a home folder or an iPhone's or iPad's app container.
    public static let dataFolder = "Library/Application Support/" + identifier
    /// What Potoo's programs on a Mac are called: the app, its build host and its session keeper.
    public static let programs = [identifier, identifier + ".build-host", identifier + ".session"]
    /// The folder on a Mac for what can be fetched again.
    public static let cacheFolder = "Library/Caches/" + identifier
    /// Where a build host keeps the programs its engines need.
    public static let engineToolsFolder = cacheFolder + "/engine-tools"
    /// The home folder MacNativeGames' tools run with.
    public static let macNativeFolder = cacheFolder + "/macnative"
    public static let hostToolFolders = [engineToolsFolder, macNativeFolder]
}
