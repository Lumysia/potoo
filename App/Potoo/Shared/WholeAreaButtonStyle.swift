import SwiftUI

struct WholeAreaButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role, action: configuration.trigger) {
            configuration.label.contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

extension PrimitiveButtonStyle where Self == WholeAreaButtonStyle {
    static var wholeArea: WholeAreaButtonStyle { WholeAreaButtonStyle() }
}
