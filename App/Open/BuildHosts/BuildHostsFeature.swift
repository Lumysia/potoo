import PotooAppModel
import SwiftUI

extension AppFeature {
    static let buildHosts = AppFeature { page in
        switch page {
        case .buildHosts(let model): AnyView(BuildHostsView(model: model))
        case .addBuildHost(let model, let code): AnyView(AddBuildHostSheet(model: model, code: code))
        case .addGame(let model, let hosts): AnyView(AddGameView(model: model, hosts: hosts))
        case .guide(let page, let guide): AnyView(GuideHostPage(page: page, guide: guide))
        default: nil
        }
    }
}
