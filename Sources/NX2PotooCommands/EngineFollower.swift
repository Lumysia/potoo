import EngineTools
import Foundation
import PotooBuildHost
import PotooHostBurrow
import PotooInterface
import PotooSystem

/// Follows what the owner chose and which versions there are, and fetches the versions that are
/// missing. A slow fetch never holds up a choice.
struct EngineFollower {
    static let pause: Duration = .seconds(300)

    let service: BuildService
    let server: BuildHostServer
    let places: HostPlaces
    let engines: EngineSetups
    let report: ReportFile

    func run() async {
        let (wanted, want) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        want.yield()
        await withTaskGroup { group in
            group.addTask { await follow(want) }
            group.addTask {
                for await _ in wanted where await !fetch() {
                    Task {
                        try? await Task.sleep(for: Self.pause)
                        want.yield()
                    }
                }
            }
        }
    }

    private func follow(_ want: AsyncStream<Void>.Continuation) async {
        await tell()
        #if os(macOS)
        while !Task.isCancelled {
            let compilers = await Xcodes.folders()
            let signals = FolderSignals(directories: [places.home, EngineFolder.root(in: places.home)] + EngineFolder.all(in: places.home).map(\.url) + compilers + importedFiles)
            do throws(Reason) {
                let setups = try engines.read(places.settings == nil ? nil : try LocalHostSettings.stored.read())
                if await service.use(setups) {
                    await tell()
                    want.yield()
                }
            } catch {
                BuildHostServer.log("engines not read: \(error)")
            }
            if await service.readCompilers() {
                await tell()
                want.yield()
            }
            await signals.next()
            signals.cancel()
        }
        #endif
    }

    #if os(macOS)
    /// Where the console keys are or will be. The folder isn't there before a first import.
    private var importedFiles: [URL] {
        guard let folder = places.keys?.deletingLastPathComponent() else { return [] }
        return [FileManager.default.fileExists(atPath: folder.path) ? folder : folder.deletingLastPathComponent()]
    }
    #endif

    private func fetch() async -> Bool {
        var isDone = true
        do throws(Reason) {
            try await service.fetchEngines { await tell() }
        } catch {
            BuildHostServer.log("an engine version is missing, trying again in \(Self.pause.formatted()): \(error)")
            isDone = false
        }
        do throws(Reason) {
            try await service.describeControl()
            report.write(problem: await service.hostEngines().isEmpty ? .engineNotSetUp : nil)
        } catch {
            BuildHostServer.log("not ready to build, trying again in \(Self.pause.formatted()): \(error)")
            report.write(problem: error)
            isDone = false
        }
        await tell()
        return isDone
    }

    private func tell() async {
        report.write(await service.hostEngines())
        await server.catalogChanged()
    }
}
