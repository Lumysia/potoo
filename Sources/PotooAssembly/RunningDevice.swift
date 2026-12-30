#if canImport(Darwin)
import Foundation
import PotooBuildClient
import PotooInstall
import PotooInterface
import PotooLibrary
#if os(macOS)
import PotooMacHost
#endif
import PotooSystem

struct RunningDevice: Sendable {
    let games: HomeMenu
    let downloads: DeviceDownloads
    #if os(macOS)
    let thisMac: LocalBuildHost
    #endif
    private let drives: Task<Void, Never>
    private let mods: Task<Void, Never>

    #if os(iOS)
    private static let cableWants: (@Sendable () -> Void)? = {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(CableWantList.changed as CFString), nil, nil, true)
    }
    #else
    private static let cableWants: (@Sendable () -> Void)? = nil
    #endif

    init(_ parts: DeviceParts) async throws(Reason) {
        let games = try HomeMenu(parts.library)
        #if os(macOS)
        let thisMac = LocalBuildHost(of: .potoo)
        let thisMacChunks: (any ThisMacChunks)? = thisMac
        self.thisMac = thisMac
        #else
        let thisMacChunks: (any ThisMacChunks)? = nil
        #endif
        let roots = BurrowPlace.fileRoots(storage: parts.storage)
        let clients = BuildClients(onDevice: parts.onDevice, asksFriends: parts.linked.usesBuildHosts) { BurrowBuildClient(roots: roots) }
        let installer = try GameInstaller(database: parts.installs, device: parts.device, library: games, client: clients, engines: parts.engines, takesDownloadedCode: parts.linked.takesDownloadedCode, storage: parts.storage, workshopKinds: parts.workshopKinds, workshop: parts.workshop, thisMacChunks: thisMacChunks, announceCableWants: Self.cableWants)
        self.games = games
        downloads = DeviceDownloads(clients: clients, installer: installer)
        drives = Task {
            for await _ in DriveChanges.stream() { await installer.drivesChanged() }
        }
        await parts.linked.amiibo?.use { title in await games.name(of: title)?.resolved(for: ["en"]) }
        let installed = parts.installed, engines = parts.engines, device = parts.device
        await parts.workshop.use(games, version: { title in
            (try? await installed.current(of: title))?.contents?.version?.display
        }) { title in
            guard let build = try? await installed.current(of: title), let runtime = try? engines.runtime(for: build) else { return nil }
            return await runtime.capabilities(of: build, on: device)
        }
        let workshop = parts.workshop
        mods = Task { await workshop.follow(FolderChanges.stream(in: workshop.folder)) }
    }

    func stop() async {
        mods.cancel()
        drives.cancel()
        await downloads.stop()
    }
}
#endif
