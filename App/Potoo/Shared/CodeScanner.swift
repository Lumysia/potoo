#if os(iOS)
import SwiftUI
import VisionKit

/// The camera page that reads a QR code: it hands over the first code `accepts` and stops.
struct ScanCodeView: View {
    let prompt: LocalizedStringKey
    let accepts: (String) -> Bool
    let found: (String) -> Void
    @Environment(\.openURL) private var openURL

    static var isSupported: Bool { DataScannerViewController.isSupported }

    var body: some View {
        Group {
            if DataScannerViewController.isAvailable {
                CodeScanner(accepts: accepts, found: found)
                    .ignoresSafeArea()
                    .overlay(alignment: .bottom) {
                        Text(prompt)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 12)
                            .glassEffect(.regular, in: .capsule)
                            .padding()
                    }
            } else {
                ContentUnavailableView {
                    Label("Camera Isn’t Available", systemImage: "camera.fill")
                } description: {
                    Text("Allow Potoo to use the camera in Settings to scan the code.")
                } actions: {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
            }
        }
        .navigationTitle("Scan Code")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct CodeScanner: UIViewControllerRepresentable {
    let accepts: (String) -> Bool
    let found: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(accepts: accepts, found: found) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let accepts: (String) -> Bool
        let found: (String) -> Void
        private var done = false

        init(accepts: @escaping (String) -> Bool, found: @escaping (String) -> Void) {
            self.accepts = accepts
            self.found = found
        }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !done else { return }
            for case .barcode(let barcode) in items {
                if let payload = barcode.payloadStringValue, accepts(payload) {
                    done = true
                    scanner.stopScanning()
                    found(payload)
                    return
                }
            }
        }
    }
}
#endif
