import SwiftUI

struct PreparationBar: View {
    let fraction: Double?

    var body: some View {
        if let fraction {
            ProgressView(value: min(max(fraction, 0), 1))
        } else {
            ProgressView()
                .progressViewStyle(.linear)
        }
    }
}
