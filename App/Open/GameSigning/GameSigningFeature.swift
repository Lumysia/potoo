import SwiftUI

extension AppFeature {
    static let gameSigning = AppFeature { page in
        switch page {
        case .gameSigning(let model): AnyView(GameSigningView(model: model))
        case .gameSigningSheet(let model): AnyView(GameSigningSheet(model: model))
        default: nil
        }
    }
}
