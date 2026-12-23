import PhotosUI
import SwiftUI

struct PhotoChooser: View {
    let choose: (Data?) async -> Void

    #if os(iOS)
    @State private var isPicking = false

    var body: some View {
        Button("Choose Photo", systemImage: "photo") { isPicking = true }
            .fullScreenCover(isPresented: $isPicking) {
                CroppingLibraryPicker { image in
                    isPicking = false
                    if let image { Task { await choose(image) } }
                }
                .ignoresSafeArea()
                .inputLayer()
            }
    }
    #else
    @State private var item: PhotosPickerItem?

    var body: some View {
        PhotosPicker(selection: $item, matching: .images) {
            Label("Choose Photo", systemImage: "photo")
        }
        .onChange(of: item) { _, item in
            guard let item else { return }
            Task {
                await choose(try? await item.loadTransferable(type: Data.self))
                self.item = nil
            }
        }
    }
    #endif
}

#if os(iOS)
/// UIKit because SwiftUI's `PhotosPicker` has no crop.
private struct CroppingLibraryPicker: UIViewControllerRepresentable {
    let done: (Data?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .photoLibrary
        picker.mediaTypes = [UTType.image.identifier]
        picker.allowsEditing = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(done: done)
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (Data?) -> Void

        init(done: @escaping (Data?) -> Void) {
            self.done = done
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            let image = (info[.editedImage] ?? info[.originalImage]) as? UIImage
            done(image?.jpegData(compressionQuality: 1))
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            done(nil)
        }
    }
}
#endif
