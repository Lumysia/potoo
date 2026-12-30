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
            group.addTask { for await _ in engines.requests { want.yield() } }
            group.addTask {
                var next: Task<Void, Never>?
                defer { next?.cancel() }
                for await _ in wanted {
                    next?.cancel()
                    let pause = await fetch() ? untilNextCheck() : Self.pause
                    next = pause.map { pause in
                        Task {
                            guard (try? await Task.sleep(for: pause)) != nil else { return }
                            want.yield()
                        }
                    }
                }
            }
        }
    }

    private func untilNextCheck() -> Duration? {
        do throws(Reason) {
            return try engines.nextCheck(try settings()).map { max(Self.pause, .seconds($0.timeIntervalSinceNow)) }
        } catch {
            return Self.pause
        }
    }

    private func follow(_ want: AsyncStream<Void>.Continuation) async {
        await tell()
        #if os(macOS)
        var frequency = (try? self.settings())?.engineUpdates
        while !Task.isCancelled {
            let compilers = await Xcodes.folders()
            let signals = FolderSignals(directories: [places.home, EngineFolder.root(in: places.home)] + EngineFolder.all(in: places.home).map(\.url) + compilers + importedFiles)
            do throws(Reason) {
                let settings = try self.settings()
                if await service.use(try engines.read(settings)) {
                    await tell()
                    want.yield()
                }
                if settings?.engineUpdates != frequency {
                    frequency = settings?.engineUpdates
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
        guard let folder = places.app?.consoleKeys.deletingLastPathComponent() else { return [] }
        return [FileManager.default.fileExists(atPath: folder.path) ? folder : folder.deletingLastPathComponent()]
    }
    #endif

    private func settings() throws(Reason) -> LocalHostSettings? {
        try places.app?.settings.read()
    }

    private func refresh() async -> Bool {
        var isDone = true
        do throws(Reason) {
            try await engines.refresh(try settings())
        } catch {
            BuildHostServer.log("engine releases not read, trying again in \(Self.pause.formatted()): \(error)")
            isDone = false
        }
        tellCheck()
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
        tellCheck()
        await server.catalogChanged()
    }

    private func tellCheck() {
        if let check = try? engines.check(try settings()) { report.write(check) }
    }
}
