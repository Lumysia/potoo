import BurrowCore
import PotooAppModel
import PotooInterface
import SwiftUI

/// A page the shared screens lead to and only some copies of the app carry. The feature it belongs
/// to draws it; its model is nil wherever the engines of a copy have no use for it.
enum FeaturePage: View {
    case amiibo(AmiiboModel)
    case consoleFiles(SystemFilesModel)
    case gameSigning(GameSigningModel)
    case gameSigningSheet(GameSigningModel)
    case buildHosts(BuildHostsModel)
    case addBuildHost(BuildHostsModel, FriendCode?)
    case addGame(AddGameModel, BuildHostsModel?)
    case guide(GuidePage, GuideModel)

    var body: some View {
        Flavour.features.lazy.compactMap { $0.page(self) }.first
    }
}

/// A part of the app with pages of its own, linked into the copies whose `Flavour` lists it.
struct AppFeature {
    let page: (FeaturePage) -> AnyView?
}
