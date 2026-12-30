import Foundation
import PotooInterface
@testable import PotooSystem
import Synchronization
import Testing

struct RemovalTests {
    private final class Place {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        var root: URL { folder.appending(path: "Support/potoo", directoryHint: .isDirectory) }
        var home: URL { root.appending(path: "BuildHost", directoryHint: .isDirectory) }
        var tools: URL { folder.appending(path: "Caches/potoo/engine-tools", directoryHint: .isDirectory) }

        deinit { try? FileManager.default.removeItem(at: folder) }

        func write(_ path: String, _ bytes: Int = 10) throws {
            let file = folder.appending(path: path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(count: bytes).write(to: file)
        }

        func has(_ path: String) -> Bool { FileManager.default.fileExists(atPath: folder.appending(path: path).path) }

        func host(output: String? = nil) throws -> HostData {
            for path in ["settings.json", "host-card.json", "burrow/nx2potoo/secrets/key", "logs/serve.log"] { try write("Support/potoo/BuildHost/" + path) }
            try write("Caches/potoo/engine-tools/uv/uv", 100)
            try write("Caches/potoo/Cache.db")
            let output = output ?? "Support/potoo/BuildHost/Builds"
            for path in ["host.sqlite", "in-use.json", "chunks/a", "jobs/1/work"] { try write("\(output)/\(path)") }
            for path in ["engines/abc/scripts", "macnative/repository/HEAD"] { try write("\(output)/\(path)", 100) }
            return HostData(home: home, output: folder.appending(path: output, directoryHint: .isDirectory), tools: [tools])
        }

        func data(_ keychain: Keychain = Keychain(group: nil)) -> LiveDeviceData {
            LiveDeviceData(root: root, library: folder.appending(path: "Library"), keychain: KeychainLeftovers(items: keychain, bundle: "io.example.app"))
        }
    }

    private final class Keychain: KeychainItems {
        let group: String?
        let held: Mutex<[String: Set<String>]>

        init(group: String?, _ held: [String: Set<String>] = [:]) {
            self.group = group
            self.held = Mutex(held)
        }

        func ownGroup() -> String? { group }
        func services(in group: String) -> [String] { held.withLock { Array($0[group] ?? []) } }
        func remove(service: String, in group: String) { held.withLock { _ = $0[group]?.remove(service) } }
    }

    @Test func removingAHostWithItsBuildsLeavesNothingOfIt() throws {
        let place = Place(), host = try place.host()
        #expect(host.contents() == HostContents(engines: 300, settings: 40, builds: 30))
        try host.remove(builds: true)
        #expect(!host.exists)
        #expect(!place.has("Support/potoo/BuildHost") && !place.has("Caches/potoo/engine-tools"))
        #expect(place.has("Caches/potoo/Cache.db"))
    }

    @Test func buildsStayUnlessAskedForAndAreFoundAgain() throws {
        let place = Place(), host = try place.host()
        try host.remove(builds: false)
        #expect(!host.exists)
        #expect(place.has("Support/potoo/BuildHost/Builds/chunks/a") && place.has("Support/potoo/BuildHost/Builds/host.sqlite"))
        #expect(!place.has("Support/potoo/BuildHost/Builds/engines") && !place.has("Support/potoo/BuildHost/burrow"))
    }

    @Test func aChosenFolderKeepsEverythingTheHostDidNotMake() throws {
        let place = Place(), host = try place.host(output: "Drive/Mine")
        try place.write("Drive/Mine/Letters/one.txt")
        try host.remove(builds: true)
        #expect(try FileManager.default.contentsOfDirectory(atPath: place.folder.appending(path: "Drive/Mine").path) == ["Letters"])
    }

    @Test func aFolderNoHostWorkedInIsNotTouched() throws {
        let place = Place()
        try place.write("Support/potoo/BuildHost/settings.json")
        try place.write("Drive/Mine/sources/main.c")
        try HostData(home: place.home, output: place.folder.appending(path: "Drive/Mine"), tools: []).remove(builds: true)
        #expect(place.has("Drive/Mine/sources/main.c"))
    }

    @Test func aBuildsFolderAnotherHostWorksInRefusesTheRemoval() throws {
        let place = Place(), host = try place.host(output: "Drive/Mine")
        let hold = HostRunFile(builds: place.folder.appending(path: "Drive/Mine")).hold(started: Date())
        #expect(hold != nil)
        #expect { try host.remove(builds: true) } throws: { ($0 as? Reason)?.code == Reason.buildsFolderInUse.code }
        #expect(host.exists && place.has("Drive/Mine/chunks/a"))
        withExtendedLifetime(hold) {}
    }

    @Test func erasingTakesTheDataTheChosenGamesAndTheSystemsCopies() async throws {
        let place = Place()
        let games = place.folder.appending(path: "Drive/Potoo Games").path
        try place.write("Support/potoo/Databases/players.sqlite", 50)
        try place.write("Drive/Potoo Games/one/game", 70)
        try place.write("Drive/other.txt")
        try place.write("Support/another-app/file")
        try place.write("Library/HTTPStorages/\(AppBundle.identifier)/a")
        try place.write("Library/HTTPStorages/\(AppBundle.identifier).other/a")
        let record = try JSONEncoder().encode(["folder": games])
        try record.write(to: place.root.appending(path: GamesFolderRecord.fileName))

        let data = place.data()
        #expect(await data.contents() == DeviceContents(games: 70, others: 60 + Int64(record.count)))
        try await data.erase()
        #expect(!FileManager.default.fileExists(atPath: games) && !place.has("Support/potoo"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: place.folder.appending(path: "Support").path) == ["another-app"])
        #expect(place.has("Drive/other.txt"))
        #expect(!place.has("Library/HTTPStorages/\(AppBundle.identifier)") && place.has("Library/HTTPStorages/\(AppBundle.identifier).other/a"))
    }

    @Test func anInterruptedRemovalIsFinishedWithoutTouchingTheNewData() throws {
        let place = Place()
        try place.write("Support/.potoo.removing-1/Databases/players.sqlite")
        try place.write("Support/potoo/Databases/players.sqlite")
        try place.data().finish()
        #expect(try FileManager.default.contentsOfDirectory(atPath: place.folder.appending(path: "Support").path) == ["potoo"])
        #expect(place.has("Support/potoo/Databases/players.sqlite"))
    }

    @Test func leftoversAreClearedOnlyFromThisCopysOwnGroup() {
        let own = "TEAM123456.io.example.app", other = "TEAM123456.io.example.app.old"
        let keychain = Keychain(group: own, [own: ["burrow.one", "burrow.two", "game-signing", "something-else"], other: ["burrow.three", "game-signing"]])
        #expect(KeychainLeftovers(items: keychain, bundle: "io.example.app").clear() == ["burrow.one", "burrow.two", "game-signing"])
        #expect(keychain.held.withLock { $0 } == [own: ["something-else"], other: ["burrow.three", "game-signing"]])
    }

    @Test func whatTheExtensionReadsIsClearedToo() {
        let group = "group.io.example.app"
        let keychain = Keychain(group: nil, [group: ["bell", "something-else"]])
        KeychainLeftovers(items: keychain, bundle: "io.example.app", shared: .init(group: group, service: "bell")).clear()
        #expect(keychain.held.withLock { $0 } == [group: ["something-else"]])
    }

    @Test(arguments: ["TEAM123456.*", "TEAM123456.shared", "TEAM123456.io.example.app.old", "io.example.app", nil])
    func aGroupThatMayBeSharedIsLeftAlone(_ group: String?) {
        let held = [group ?? "none": Set(["burrow.one", "game-signing"])]
        let keychain = Keychain(group: group, held)
        #expect(KeychainLeftovers(items: keychain, bundle: "io.example.app").clear().isEmpty)
        #expect(keychain.held.withLock { $0 } == held)
    }

    @Test(arguments: [true, false])
    func theHostsOwnAppLeavesOnlyBuildsThePersonKept(keepsBuilds: Bool) throws {
        let place = Place(), app = "Library/Application Support/host"
        for path in ["Console/prod.keys", "Logs/a.log"] { try place.write("\(app)/\(path)") }
        if keepsBuilds { try place.write("\(app)/BuildHost/Builds/chunks/a") }
        try place.write("Library/Caches/host/engine-tools/uv")
        try place.write("Library/Caches/other/engine-tools/uv")
        try AppTraces(of: ["host"], library: place.folder.appending(path: "Library")).remove(beside: place.folder.appending(path: "\(app)/BuildHost"))
        #expect(place.has(app) == keepsBuilds && place.has("\(app)/BuildHost/Builds/chunks/a") == keepsBuilds)
        #expect(!place.has("\(app)/Console") && !place.has("Library/Caches/host") && place.has("Library/Caches/other/engine-tools/uv"))
    }

    @Test func theAppsWithAHostShareNothing() {
        let apps = HostApp.allCases
        #expect(Set(apps.map(\.agent) + apps.map(\.identifier)).count == apps.count * 2)
        #expect(Set(apps.map(\.home) + apps.flatMap(\.tools.all)).count == apps.count * 3)
        #expect(!HostApp.buildHost.identifier.hasPrefix(HostApp.potoo.identifier + "."))
    }
}
