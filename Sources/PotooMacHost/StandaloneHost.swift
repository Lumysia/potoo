#if os(macOS)
import Foundation
import PotooAppModel
import PotooInterface
import PotooSystem

/// What the small app that is only a build host shows and runs.
@MainActor public final class StandaloneHost {
    public let model: ThisMacHostModel
    public let activity: BuildHostActivityModel
    public let console: SystemFilesModel

    private let app = HostApp.buildHost
    private let host: LocalBuildHost

    /// `console` keeps the console's files beside the keys file it is given.
    public init(console files: (_ keysFile: URL) -> any SystemFiles) {
        host = LocalBuildHost(of: app)
        model = ThisMacHostModel(host: host)
        activity = BuildHostActivityModel(host: host)
        console = SystemFilesModel(files: files(app.consoleKeys))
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
