import CoreImage.CIFilterBuiltins
import SwiftUI

struct QRCodeImage: View {
    let text: String
    let width: CGFloat

    var body: some View {
        if let image = Self.image(for: Data(text.utf8)) {
            image
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: width)
                .accessibilityLabel(Text("Code to scan"))
        }
    }

    private static func image(for data: Data) -> Image? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = data
        filter.correctionLevel = "M"
        guard let output = filter.outputImage, let cgImage = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return Image(decorative: cgImage, scale: 1)
    }
}
