import EngineTools
import Foundation
import PotooBuildHost
import PotooHostBurrow
import PotooInterface
import PotooSystem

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
                while (try? await Task.sleep(for: EngineSetups.day)) != nil { want.yield() }
            }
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
                if await service.use(try engines.read(try settings())) {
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
    private var importedFiles: [URL] {
        guard let folder = places.keys?.deletingLastPathComponent() else { return [] }
        return [FileManager.default.fileExists(atPath: folder.path) ? folder : folder.deletingLastPathComponent()]
    }
    #endif

    private func settings() throws(Reason) -> LocalHostSettings? {
        places.settings == nil ? nil : try LocalHostSettings.stored.read()
    }

    private func refresh() async -> Bool {
        var isDone = true
        do throws(Reason) {
            try await engines.refresh(try settings())
        } catch {
            BuildHostServer.log("engine releases not read, trying again in \(Self.pause.formatted()): \(error)")
            isDone = false
        }
        do throws(Reason) {
            if await service.use(try engines.read(try settings())) { await tell() }
        } catch {
            BuildHostServer.log("engines not read: \(error)")
        }
        return isDone
    }

    private func fetch() async -> Bool {
        var isDone = await refresh()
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
