import Foundation
import PotooInterface
import PotooSigning

extension GameLayout {
    var bundle: GameBundle {
        GameBundle(FileManager.default.fileExists(atPath: framework.path) ? framework : app)
    }

    func prepareCode(with signer: DeviceSigner) throws(Reason) {
        #if os(macOS)
        try? GameIdentity(app: app).apply()
        #endif
        try signer.prepare(bundle)
    }
}
