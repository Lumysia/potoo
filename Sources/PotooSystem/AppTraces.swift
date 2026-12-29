import Foundation
import PotooInterface

/// What the system keeps for a Mac app by its identifier, in a home's Library folder.
public struct AppTraces: Sendable {
    private let programs: [String]
    private let library: URL?

    public init(of programs: [String], library: URL?) {
        self.programs = programs
        self.library = library
    }

    var items: [URL] {
        guard let library else { return [] }
        return programs.flatMap { program in
            ["Caches/\(program)", "HTTPStorages/\(program)", "HTTPStorages/\(program).binarycookies", "WebKit/\(program)", "Saved Application State/\(program).savedState"]
        }.map { library.appending(path: $0) }
    }

    public func remove() throws(Reason) {
        for item in items { try GamesFolder.remove(item) }
    }

    /// Removes what an app that is only a build host kept in its folder beside the host itself,
    /// which its own removal took except for builds the person kept.
    public func remove(beside host: URL) throws(Reason) {
        let folder = host.deletingLastPathComponent()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name != host.lastPathComponent { try GamesFolder.remove(folder.appending(path: name)) }
        if (try? GamesFolder.isFree(folder)) == true { try GamesFolder.remove(folder) }
        try remove()
    }

    /// Comes last before the app quits, since anything it still sets makes the file again.
    public func forgetPreferences() {
        for program in Set(programs + [Bundle.main.bundleIdentifier].compactMap(\.self)) {
            UserDefaults.standard.removePersistentDomain(forName: program)
            UserDefaults.standard.synchronize()
            if let library { try? GamesFolder.remove(library.appending(path: "Preferences/\(program).plist")) }
        }
    }
}
