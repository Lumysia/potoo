#if os(macOS)
import Foundation
import PotooAppModel
import PotooConsole
import PotooInterface
import PotooSystem

/// What the small app that is only a build host shows and runs.
@MainActor public final class StandaloneHost {
    public let model: ThisMacHostModel
    public let activity: BuildHostActivityModel
    public let console: SystemFilesModel

    private let app = HostApp.buildHost
    private let host: LocalBuildHost

    public init() {
        host = LocalBuildHost(of: app)
        model = ThisMacHostModel(host: host)
        activity = BuildHostActivityModel(host: host)
        console = SystemFilesModel(files: ConsoleSystemFiles(keysFile: app.consoleKeys, systemFolder: app.consoleKeys.deletingLastPathComponent()))
        Log.send(to: LiveLog(folder: app.folder.appending(path: "Logs", directoryHint: .isDirectory), subsystem: app.identifier))
    }

    public func follow() async {
        await host.registerUpdatedProgram()
        await model.follow()
    }

    /// Ends the app after its host was removed, leaving only builds the person kept.
    public func quit() async {
        let traces = AppTraces(of: [app.identifier, app.agent], library: .libraryDirectory)
        try? traces.remove(beside: app.home)
        traces.forgetPreferences()
        exit(0)
    }
}
#endif
