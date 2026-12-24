import Foundation
import PotooInterface
import PotooSigning

extension GameLayout {
    var bundle: GameBundle {
        GameBundle(FileManager.default.fileExists(atPath: framework.path) ? framework : app)
    }

    /// Gives a Mac game its names and icon, then the code its signature, which seals them.
    func prepareCode(with signer: DeviceSigner) throws(Reason) {
        #if os(macOS)
        try? GameIdentity(app: app).apply()
        #endif
        try signer.prepare(bundle)
    }
}
