import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import Vision

struct CodeReaderRows: View {
    let accepts: (String) -> Bool
    let scan: () -> Void
    let found: (String) -> Void
    @State private var isChoosing = false
    @State private var isUnreadable = false
    #if os(iOS)
    @State private var photo: PhotosPickerItem?
    #endif

    var body: some View {
        #if os(iOS)
        if ScanCodeView.isSupported {
            Button("Scan Code", systemImage: "qrcode.viewfinder", action: scan)
                .controllerFocus(action: scan)
        }
        Button("Choose Photo", systemImage: "photo") { isChoosing = true }
            .controllerFocus { isChoosing = true }
            .photosPicker(isPresented: $isChoosing, selection: $photo, matching: .images)
            .onChange(of: photo) { _, item in
                guard let item else { return }
                photo = nil
                Task { await read(try? await item.loadTransferable(type: Data.self)) }
            }
            .question(isPresented: $isUnreadable, style: .alert) { .failure(Text("No matching code was found in this image.")) }
        #else
        Button("Choose Image…", systemImage: "photo") { isChoosing = true }
            .controllerFocus { isChoosing = true }
            .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.image]) { result in
                guard case .success(let file) = result else { return }
                Task { await read(Self.contents(of: file)) }
            }
            .question(isPresented: $isUnreadable, style: .alert) { .failure(Text("No matching code was found in this image.")) }
        #endif
    }

    private func read(_ image: Data?) async {
        guard let image else { return }
        if let payload = await CodeImage.payloads(in: image).first(where: accepts) {
            found(payload)
        } else {
            isUnreadable = true
        }
    }

    private static func contents(of file: URL) -> Data? {
        let isScoped = file.startAccessingSecurityScopedResource()
        defer { if isScoped { file.stopAccessingSecurityScopedResource() } }
        return try? Data(contentsOf: file)
    }
}

enum CodeImage {
    static func payloads(in image: Data) async -> [String] {
        var request = DetectBarcodesRequest()
        request.symbologies = [.qr]
        let barcodes = (try? await request.perform(on: image)) ?? []
        return barcodes.compactMap(\.payloadString)
    }
}

extension View {
    @ViewBuilder
    func codeScanner(isPresented: Binding<Bool>, prompt: LocalizedStringKey, accepts: @escaping (String) -> Bool, found: @escaping (String) -> Void) -> some View {
        #if os(iOS)
        navigationDestination(isPresented: isPresented) {
            ScanCodeView(prompt: prompt, accepts: accepts) { payload in
                isPresented.wrappedValue = false
                found(payload)
            }
            .controllerBack()
        }
        #else
        self
        #endif
    }
}
