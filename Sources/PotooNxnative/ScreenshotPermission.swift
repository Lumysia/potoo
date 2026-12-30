#if os(iOS)
import Photos
import PotooInterface

extension Permission {
    /// The games save their screenshots to the photo library.
    public static let screenshots = Permission(
        "PhotoLibraryAdd", title: "Add to Photos", purpose: "Save the screenshots you take in games", symbol: "photo.badge.plus",
        state: {
            switch PHPhotoLibrary.authorizationStatus(for: .addOnly) {
            case .notDetermined: .notAsked
            case .authorized, .limited: .allowed
            default: .denied
            }
        },
        request: { _ = await PHPhotoLibrary.requestAuthorization(for: .addOnly) }
    )
}
#endif
