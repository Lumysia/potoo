import SwiftUI

extension AppFeature {
    static let console = AppFeature { page in
        switch page {
        case .amiibo(let model): AnyView(AmiiboView(model: model))
        case .consoleFiles(let model): AnyView(ConsoleFilesView(model: model))
        default: nil
        }
    }
}
