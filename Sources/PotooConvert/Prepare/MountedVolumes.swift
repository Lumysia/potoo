import Foundation

public struct UnmountedSaveFolder: Hashable, Sendable {
    public var title: String
    public var folder: String
    public var volume: String
}

public enum MountedVolumes {
    public static func unmountedSaveFolders(home: URL, isMounted: (String) -> Bool = isMounted) -> [UnmountedSaveFolder] {
        let games = home.appendingPathComponent("Library/Application Support/nxnative")
        return Files.names(in: games).compactMap { name in
            guard let line = Files.text(games.appendingPathComponent(name).appendingPathComponent("save-location"))?.split(whereSeparator: \.isNewline).first else { return nil }
            let folder = String(line).trimmingSlashes
            guard let volume = SaveVolumes.volume(of: folder), !isMounted(volume) else { return nil }
            return UnmountedSaveFolder(title: name, folder: folder, volume: volume)
        }
    }

    public static func isMounted(_ volume: String) -> Bool {
        let url = URL(fileURLWithPath: volume, isDirectory: true)
        #if canImport(Darwin)
        return (try? url.resourceValues(forKeys: [.isVolumeKey]).isVolume) == true
        #else
        return Files.isDirectory(url)
        #endif
    }
}
