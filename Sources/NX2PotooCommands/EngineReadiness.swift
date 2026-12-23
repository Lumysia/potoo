import PotooBuildHost
import PotooHostBurrow
import PotooInterface

/// Gets a serving host ready to build: its engine and what it reads with it. While that fails
/// the host goes on serving the builds it has, tells the app why, and tries again.
struct EngineReadiness {
    static let pause: Duration = .seconds(300)

    let service: BuildService
    let server: BuildHostServer
    let report: ReportFile

    func run() async {
        while !Task.isCancelled {
            do throws(Reason) {
                try await service.getReady()
                report.write(problem: nil)
                await server.catalogChanged()
                return
            } catch {
                BuildHostServer.log("not ready to build, trying again in \(Self.pause.formatted()): \(error)")
                report.write(problem: error)
                try? await Task.sleep(for: Self.pause)
            }
        }
    }
}
