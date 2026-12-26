import SwiftUI

struct ExpandingRow: View {
    let title: LocalizedStringKey
    @Binding var isExpanded: Bool

    var body: some View {
        Section {
            Button(action: toggle) {
                HStack {
                    Text(title)
                    Spacer()
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
            }
            .buttonStyle(.wholeArea)
            .controllerFocus(action: toggle)
            .accessibilityValue(isExpanded ? Text("Expanded") : Text("Collapsed"))
        }
    }

    private func toggle() {
        withAnimation { isExpanded.toggle() }
    }
}
