import SwiftUI

struct ExpandingRow: View {
    let title: LocalizedStringKey
    var detail: Text?
    @Binding var isExpanded: Bool

    var body: some View {
        Section {
            Button(action: toggle) {
                HStack {
                    Text(title)
                    Spacer()
                    if let detail {
                        detail.foregroundStyle(.secondary)
                    }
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
