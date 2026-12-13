import PotooAppModel
import PotooAssembly
import PotooInterface
import SwiftUI

@main
struct PotooApp: App {
    @State private var startup = Startup.starting

    var body: some Scene {
        WindowGroup {
            Group {
                switch startup {
                case .starting:
                    ProgressView()
                case .ready(let model):
                    RootView(model: model)
                        .task { await model.run() }
                        .onOpenURL { model.open($0) }
                case .failed(let reason):
                    ContentUnavailableView("Potoo Couldn’t Start", systemImage: "exclamationmark.triangle", description: Text(verbatim: reason.description))
                }
            }
            .task { await start() }
        }
        #if os(macOS)
        Settings {
            if case .ready(let model) = startup {
                MacSettings(app: model)
            }
        }
        #endif
    }

    private func start() async {
        guard case .starting = startup else { return }
        let launch = LaunchOptions()
        do throws(Reason) {
            let model = AppModel(services: try await Assembly.live(root: Assembly.defaultRoot, deviceClass: .current))
            if let route = launch.route { model.open(route) }
            startup = .ready(model)
        } catch {
            startup = .failed(error)
        }
    }
}

private enum Startup {
    case starting
    case ready(AppModel)
    case failed(Reason)
}

private struct LaunchOptions {
    var route: AppRoute?

    init(defaults: UserDefaults = .standard) {
        if let link = defaults.string(forKey: "PotooRoute"), let url = URL(string: link) {
            route = try? AppRoute(url: url)
        }
    }
}

extension DeviceClass {
    static var current: DeviceClass {
        #if os(macOS)
        .mac
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? .iPad : .iPhone
        #endif
    }
}
