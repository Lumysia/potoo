import Foundation
import PotooInterface

/// The app's data folder and the copies the system keeps for it. The folder is renamed before
/// anything in it is deleted, so Potoo never opens half of its data.
public struct LiveDeviceData: DeviceData {
    static let aside = ".removing-"

    let root: URL
    let library: URL?
    let volumes: URL
    let keychain: KeychainLeftovers

    public init(root: URL, library: URL?, keychain: KeychainLeftovers, volumes: URL = FolderPresence.volumes) {
        self.root = root
        self.library = library
        self.keychain = keychain
        self.volumes = volumes
    }

    /// What the system keeps for a Mac app by its identifier, in a home's Library folder.
    static func systemItems(in library: URL) -> [URL] {
        AppBundle.programs.flatMap { program in
            ["Caches/\(program)", "HTTPStorages/\(program)", "HTTPStorages/\(program).binarycookies", "WebKit/\(program)", "Saved Application State/\(program).savedState"]
        }.map { library.appending(path: $0) }
    }

    public func contents() async -> DeviceContents {
        let all = size(of: root)
        let host = size(of: root.appending(path: LocalHostSettings.home.lastPathComponent))
        let system = library.map { Self.systemItems(in: $0).reduce(0) { $0 + size(of: $1) } } ?? 0
        guard let games = Self.chosenGames(in: root) else {
            let installs = size(of: root.appending(path: AppFolder.installs.rawValue))
            return DeviceContents(games: installs, others: max(0, all - host - installs) + system)
        }
        let isConnected = FolderPresence.of(games, volumes: volumes) != .disconnected
        return DeviceContents(games: isConnected ? size(of: games) : nil, others: max(0, all - host) + system, gamesVolume: FolderPresence.volumeName(of: games, volumes: volumes))
    }

    /// A copy without a data folder is new here, so what an earlier install left in the keychain
    /// is cleared before anything reads it.
    @discardableResult
    public func startAfresh() -> [String] {
        GamesFolder.exists(root) ? [] : keychain.clear()
    }

    public func erase() async throws(Reason) {
        if GamesFolder.exists(root) {
            try GamesFolder.rename(root, to: root.deletingLastPathComponent().appending(path: Self.prefix(of: root) + UUID().uuidString))
        }
        try finish()
        for item in library.map(Self.systemItems) ?? [] { try GamesFolder.remove(item) }
        keychain.clear()
    }

    public func quit() async {
        for program in Set(AppBundle.programs + [Bundle.main.bundleIdentifier].compactMap(\.self)) {
            UserDefaults.standard.removePersistentDomain(forName: program)
            UserDefaults.standard.synchronize()
            if let library { try? GamesFolder.remove(library.appending(path: "Preferences/\(program).plist")) }
        }
        try? GamesFolder.remove(root)
        exit(0)
    }

    /// Deletes what an interrupted removal left. The chosen games folder goes first, since only
    /// the renamed folder still says where it is.
    public func finish() throws(Reason) {
        let parent = root.deletingLastPathComponent()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? []
        for name in names where name.hasPrefix(Self.prefix(of: root)) {
            let left = parent.appending(path: name, directoryHint: .isDirectory)
            if let games = Self.chosenGames(in: left), FolderPresence.of(games, volumes: volumes) == .connected { try GamesFolder.remove(games) }
            try GamesFolder.remove(left, last: GamesFolderRecord.fileName)
        }
    }

    private static func prefix(of root: URL) -> String { ".\(root.lastPathComponent)\(aside)" }

    /// The games folder the person chose, which Potoo made itself under its own name.
    private static func chosenGames(in root: URL) -> URL? {
        guard let data = try? Data(contentsOf: root.appending(path: GamesFolderRecord.fileName)),
              let folder = (try? JSONDecoder().decode(GamesFolderRecord.Stored.self, from: data))?.folder else { return nil }
        let games = URL(fileURLWithPath: folder, isDirectory: true)
        return games.lastPathComponent == LiveGamesStorage.folderName ? games : nil
    }

    private func size(of folder: URL) -> Int64 {
        GamesFolder.exists(folder) ? (try? FolderCopy.size(of: folder)) ?? 0 : 0
    }
}
